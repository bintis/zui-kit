// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const zui = @import("zui");
const types = @import("../types.zig");
const tokens = @import("../tokens.zig");
const units = @import("../units.zig");
const features = @import("../features.zig");
const loop = @import("loop");
const glass_mod = @import("../glass/glass.zig");
const icons = @import("../icons.zig");
const window = @import("../window/window.zig");
const layout = @import("../layout/layout.zig");
const paint = @import("paint.zig");
const fixtures = @import("../fixtures.zig");
const pictures = @import("pictures");
const fades = @import("fades.zig");
const Stage = if (features.active.glass) @import("../glass/stage.zig").Stage else struct {};

const Allocator = std.mem.Allocator;
const Rect = units.Rect;
const Color = units.Color;
const Transition = types.Transition;
const Command = zui.Command;
pub const Radii = @Vector(4, f32);
const square: Radii = @splat(0);
const identity = [6]f32{ 1, 0, 0, 1, 0, 0 };
const kappa = 0.5522847498;
const depth_limit = 64;
const layer_limit = 8;
const icon_ops = 256;
const keep_bytes = 64 << 10;
const cover_wait_ns = 1500 * std.time.ns_per_us;
const cover_late_ns = std.time.ns_per_ms;
const slow_us = 3500;
const run_gap_ns = 100 * std.time.ns_per_ms;
const slot_ns = 5 * std.time.ns_per_ms;

const Push = struct { tag: zui.Tag = 0, group: zui.Group };
const Op = union(enum) { item: struct { tag: zui.Tag, value: zui.Item }, push: Push, pop };
const Level = struct {
    pending: zui.Group = .{},
    pushed: u32 = 0,
    scale: @Vector(2, f32) = .{ 1, 1 },
    offset: @Vector(2, f32) = .{ 0, 0 },
    view: [4]f32 = .{ -1e9, -1e9, 1e9, 1e9 },
    home: u32 = 0,
};
const Waiting = struct { key: []u8, sent: bool = false };
const Absent = struct { keys: [256]u64 = undefined, count: usize = 0 };
const lost_ns = 500 * std.time.ns_per_ms;
const Lost = struct {
    keys: [128]u64 = undefined,
    since_ns: [128]u64 = undefined,
    count: usize = 0,
    first_ns: u64 = std.math.maxInt(u64),
    told: bool = false,
};
const Run = struct {
    from_ns: u64 = 0,
    images: u32 = 0,
    most: u64 = 0,
    cpu: @Vector(7, u64) = @splat(0),
    counts: @Vector(2, u64) = @splat(0),
    unseen: @Vector(2, u64) = @splat(0),
    slot: @Vector(3, u64) = @splat(0),
    worst: @Vector(3, u64) = @splat(0),
};

pub const Painter = struct {
    gpa: Allocator,
    canvas: *zui.Canvas,
    scene: *zui.Scene,
    arena: std.heap.ArenaAllocator,
    theme: tokens.Theme = tokens.dark_theme,
    tag: zui.Tag = 0,
    count: zui.Tag = 0,
    ease: ?zui.Ease = null,
    still: bool = false,
    access: glass_mod.Access = .{},
    look: tokens.Look = tokens.look.dark,
    scale: f32 = 1,
    zoom: f32 = 1,
    swell: paint.Swell = .{},
    area: Rect = .{},
    shown: zui.Frame = .{ .drawn = false, .more = false, .instances = 0, .draws = 0 },
    due_ns: u64 = std.math.maxInt(u64),
    levels: [depth_limit]Level = @splat(.{}),
    loose: u64 = 0,
    lost: u32 = 0,
    dirty: bool = false,
    backdrop: f32 = 1,
    cleared: zui.Color = @splat(-1),
    blur_scale: f32 = 1,
    trace: bool,
    top: usize = 0,
    layers: [layer_limit]std.ArrayList(Op) = @splat(.empty),
    bounds: [layer_limit]Rect = @splat(.{}),
    rounds: [layer_limit]f32 = @splat(0),
    tones: [layer_limit][2]f32 = @splat(.{ 1, 1 }),
    depth: usize = 0,
    waiting: std.ArrayList(Waiting) = .empty,
    absent: [2]Absent = @splat(.{}),
    lost_covers: [2]Lost = @splat(.{}),
    counted: bool = false,
    covers: ?struct { *paint.decoder.Queue, loop.WakerRef } = null,
    covers_until_ns: u64 = 0,
    left_ns: u64 = 0,
    answers: bool = false,
    ahead: bool = false,
    spare: ?*window.Window = null,
    sparse: bool = false,
    turns: bool = false,
    fade: ?fades.Wait = null,
    icon_scale: f32 = 0,
    beyond: bool = false,
    begun_ns: u64 = 0,
    tick_ns: u64 = std.math.maxInt(u64),
    lap_ns: u64 = 0,
    paint_cpu: u64 = 0,
    image: [3]u64 = @splat(0),
    changed: struct { usize, Rect } = .{ 0, .{} },
    run: Run = .{},
    held: zui.Memory = .{},
    parked: u64 = 0,
    stage: Stage = .{},

    pub threadlocal var work: [17]u64 = @splat(0);

    pub fn open(gpa: Allocator, trace: bool, win: *window.Window) paint.Error!*Painter {
        const surface = win.surface();
        const target: zui.Surface = .{ .display = surface.connection, .window = surface.window };
        const size = win.size();
        const canvas = try zui.Canvas.open(gpa, target, extent(size, 1));
        errdefer canvas.close();
        if (comptime builtin.os.tag == .windows) if (win.outmoded()) {
            canvas.detach();
            try win.rebuild();
            const made = win.surface();
            try canvas.attach(.{ .display = made.connection, .window = made.window });
        };
        return onCanvas(gpa, trace, canvas, size);
    }

    pub fn onCanvas(gpa: Allocator, trace: bool, canvas: *zui.Canvas, size: window.Size) !*Painter {
        const p = try gpa.create(Painter);
        if (!canvas.atlas.device.compressed) pictures.compresses.store(false, .monotonic);
        const sc = canvas.scene(0);
        const arena: std.heap.ArenaAllocator = .init(units.pages);
        p.* = .{ .gpa = gpa, .trace = trace, .canvas = canvas, .scene = sc, .arena = arena };
        p.resize(size);
        return p;
    }

    pub fn close(p: *Painter) void {
        for (p.waiting.items) |entry| p.gpa.free(entry.key);
        p.waiting.deinit(p.gpa);
        if (comptime features.active.glass) p.stage.deinit(p.gpa);
        p.arena.deinit();
        p.canvas.close();
        p.gpa.destroy(p);
    }

    pub fn resize(p: *Painter, size: window.Size) void {
        const scale = p.scale;
        const area = p.area;
        p.scale = size.scale * p.zoom;
        p.canvas.resize(extent(size, p.zoom));
        const held = 1 + layout.room_views + 2 * layout.built_slack_views;
        const pixels = size.pixels();
        const view: f32 = @floatFromInt(@as(u64, pixels.width) * pixels.height * @sizeOf([4]u8));
        p.canvas.atlas.textures.limits = .{ paint.small_picture_limit, @intFromFloat(view * held) };
        const whole: @Vector(2, f32) = .{ @floatFromInt(size.width), @floatFromInt(size.height) };
        const room = whole / @as(@Vector(2, f32), @splat(p.zoom));
        p.area = .{ .w = room[0], .h = room[1] };
        if (scale != p.scale or !std.meta.eql(area, p.area)) p.canvas.damage(p.area);
    }

    pub fn begin(p: *Painter, damage: []const Rect) bool {
        _ = p.arena.reset(.retain_capacity);
        p.top = 0;
        p.depth = 0;
        p.layers = @splat(.empty);
        p.levels[0] = .{};
        p.loose = 0;
        p.lost = 0;
        p.dirty = false;
        p.absent[0].count = 0;
        const lost = &p.lost_covers[0];
        lost.count, lost.first_ns, lost.told = .{ 0, std.math.maxInt(u64), false };
        p.begun_ns = units.clock(.MONOTONIC);
        p.lap_ns = p.begun_ns;
        p.paint_cpu = units.clock(.THREAD_CPUTIME_ID);
        const use: units.ThreadUse = .now();
        units.parts.saw(use.read);
        units.parts.use = use;
        work[8] -%= use.pages;
        p.covers_until_ns = if (p.answers) p.begun_ns + cover_wait_ns else 0;
        p.due_ns = std.math.maxInt(u64);
        for (damage) |rect| {
            p.dirty = p.dirty or (rect.w > 0 and rect.h > 0);
            p.canvas.damage(rect);
        }
        p.scene.begin();
        return true;
    }

    pub fn present(p: *Painter, motions: []const paint.Motion) bool {
        while (p.top > 0) p.restore();
        p.release();
        p.endScene();
        work[8] +%= units.faults(.thread);
        p.counted = p.scene == p.canvas.scene(0);
        var whole = !p.scene.failed;
        for (motions) |m| p.animate(m) catch {
            whole = false;
        };
        p.flip();
        return whole;
    }

    pub fn endScene(p: *Painter) void {
        work[7] -%= units.clock(.THREAD_CPUTIME_ID);
        p.scene.end();
        work[7] +%= units.clock(.THREAD_CPUTIME_ID);
        p.lap(.ends, 0);
    }

    pub fn lap(p: *Painter, at: @FieldType(units.Waited, "at"), scene: u32) void {
        p.lap_ns = units.parts.wait(p.lap_ns, at, scene);
    }

    pub fn show(p: *Painter) void {
        p.dirty = false;
        p.paint_cpu = units.clock(.THREAD_CPUTIME_ID);
        if (!p.unchanged()) return p.flip();
        p.shown.drawn = false;
        p.shown.instances, p.shown.draws = .{ 0, 0 };
    }

    fn unchanged(p: *const Painter) bool {
        if (p.shown.more or p.turns or p.shown.step_ns != std.math.maxInt(u64)) return false;
        if (p.canvas.atlas.textures.running) return false;
        for (&p.canvas.scenes) |*s| if (s.moved or s.fresh) return false;
        return p.settled();
    }

    fn settled(p: *const Painter) bool {
        const c = p.canvas;
        const t = c.target;
        if (t.recording or t.changed() or t.unread > 0) return false;
        if (c.atlas.textures.uploads.items.len > 0) return false;
        for (&c.scenes) |*s| if (s.whole or s.damage.items.len > 0) return false;
        return std.meta.eql(p.cleared, p.ground());
    }

    fn holds(p: *const Painter, now_ns: u64) bool {
        const held = p.fade orelse return false;
        if (now_ns >= held.until_ns or !p.settled()) return false;
        return held.mark == fades.markOf(p.canvas);
    }

    pub fn spent(p: *const Painter, next: usize) bool {
        const x = &p.canvas.atlas.textures;
        return x.running and x.uploaded + next > paint.decoder.ready_bytes;
    }

    pub fn ground(p: *const Painter) zui.Color {
        var color = p.theme.background;
        const tint = if (p.theme.veil[3] < 1) p.theme.veil[3] else 0;
        color[3] *= p.backdrop * (1 - tint) / (1 - tint * p.backdrop);
        return color;
    }

    fn flip(p: *Painter) void {
        if (p.ahead) return;
        if (comptime @hasDecl(window.Window, "told")) if (p.spare) |win| if (win.told()) {
            win.draw_now, p.dirty = .{ true, true };
            return;
        };
        const color = p.ground();
        if (!std.meta.eql(p.cleared, color)) p.canvas.damage(p.area);
        p.cleared = color;
        const was = units.meter.enter(.submit);
        defer _ = units.meter.enter(was);
        const sent_cpu = units.clock(.THREAD_CPUTIME_ID);
        const now_ns = @min(units.clock(.MONOTONIC), p.tick_ns);
        if (p.holds(now_ns)) {
            p.canvas.atlas.textures.running = false;
            p.shown = .{ .drawn = false, .more = false, .instances = 0, .draws = 0 };
        } else {
            if (p.fade) |held| fades.finish(p.canvas, held, now_ns);
            fades.lead(p.canvas, now_ns);
            const parts = p.canvas.scene(0).damage.items;
            p.changed = .{ parts.len, if (parts.len > 0) parts[0] else .{} };
            for (parts) |r| p.changed[1] = p.changed[1].join(r);
            p.shown = p.canvas.frame(now_ns, color);
            const due_ns = fades.turning(p.canvas, now_ns);
            p.turns = due_ns != null;
            p.shown.step_ns = due_ns orelse p.shown.step_ns;
            const steps = !p.turns and p.sparse and p.shown.more and p.settled();
            p.fade = if (steps) fades.wait(p.canvas, now_ns, color) else null;
        }
        if (p.fade) |held| p.shown.more, p.shown.step_ns = .{ false, held.until_ns -| now_ns };
        if (p.shown.drawn) p.tellImage(sent_cpu) else {
            const spent_ns = units.clock(.THREAD_CPUTIME_ID) -| p.paint_cpu;
            p.run.unseen += @as(@Vector(2, u64), .{ 1, spent_ns });
            work[16] += spent_ns;
        }
        if (p.trace and p.shown.drawn) p.tracePresent();
    }

    fn tellImage(p: *Painter, sent_cpu: u64) void {
        const cpu, const ns, const faults = p.image;
        const us = std.time.ns_per_us;
        p.image = .{
            units.clock(.THREAD_CPUTIME_ID),
            units.clock(.MONOTONIC),
            units.faults(.thread),
        };
        const use = work;
        work = @splat(0);
        const all_us = (p.image[0] - cpu) / us;
        const painted, const sent = .{ sent_cpu - p.paint_cpu, p.image[0] - sent_cpu };
        const paint_us = painted / us;
        if (p.image[1] - ns > run_gap_ns) {
            p.tellRun(ns);
            p.run = .{ .from_ns = p.image[1] };
        } else {
            const before = p.paint_cpu -| cpu;
            const whole = p.image[0] - cpu;
            const parts = [_]u64{ whole, before, painted, sent, use[0], use[2], use[3] };
            p.run.cpu += @as(@Vector(7, u64), parts);
            p.run.counts += @as(@Vector(2, u64), .{ use[9], p.image[2] - faults });
            p.run.most = @max(p.run.most, whole);
            p.run.images += 1;
            if (p.image[1] - p.run.slot[0] > slot_ns) p.run.slot = .{ ns, 0, 0 };
            p.run.slot += @as(@Vector(3, u64), .{ 0, whole, 1 });
            if (p.run.slot[1] > p.run.worst[1]) p.run.worst = p.run.slot;
        }
        if (cpu == 0 or (all_us <= slow_us and paint_us <= slow_us / 3)) return;
        const held = &p.canvas.scene(0).now;
        const line = "image at {d} ns: {d} us of CPU in {d} us, {d} before the paint, " ++
            "{d} in the paint, {d} to send it, pages in {d}, layout {d}, {d} texts shaped, " ++
            "text layouts {d}, glyphs {d}, cover reads {d}; the paint: {d} to ask for covers, " ++
            "{d} for late ones of {d} pictures, {d} to end the scenes, pages in {d}, " ++
            "{d} nodes drawn, {d} out of view, {d} groups, {d} items, {d} eased, " ++
            "{d} icon parts; of the text layouts {d} us to shape, {d} pages in the " ++
            "slow ones; {d} changed parts in {any}; {d} us in paints with no image before it";
        std.log.scoped(.app).info(line, .{
            p.image[1],
            all_us,
            (p.image[1] - ns) / us,
            (p.paint_cpu -| cpu) / us,
            paint_us,
            sent / us,
            p.image[2] - faults,
            use[0] / us,
            use[1],
            use[11] / us,
            use[2] / us,
            use[3] / us,
            use[4] / us,
            use[5] / us,
            use[6],
            use[7] / us,
            use[8],
            use[9],
            use[10],
            held.nodes.items.len,
            held.items.items.len,
            held.eased.items.len,
            use[13],
            use[14] / us,
            use[15],
            p.changed[0],
            [4]f32{ p.changed[1].x, p.changed[1].y, p.changed[1].w, p.changed[1].h },
            use[16] / us,
        });
    }

    fn tellRun(p: *const Painter, end_ns: u64) void {
        const each: @Vector(7, u64) = @splat(std.time.ns_per_us);
        const got = &p.run;
        if (got.images < 16) return;
        const line = "images from {d} to {d} ns: {d} images, most {d} us of CPU; us of all, " ++
            "before the paint, in the paint, to send it, layout, glyphs, cover reads {any}; " ++
            "nodes drawn, pages in {any}; {d} paints with no image took {d} us; most in 5 ms: " ++
            "{d} us for {d} images from {d} ns";
        std.log.scoped(.app).info(line, .{
            got.from_ns,
            end_ns,
            got.images,
            got.most / std.time.ns_per_us,
            @as([7]u64, got.cpu / each),
            @as([2]u64, got.counts),
            got.unseen[0],
            got.unseen[1] / std.time.ns_per_us,
            got.worst[1] / std.time.ns_per_us,
            got.worst[2],
            got.worst[0],
        });
    }

    pub fn setAccess(p: *Painter, access: glass_mod.Access) void {
        p.access = access;
    }

    pub fn moving(p: *const Painter) bool {
        return p.shown.more;
    }

    pub fn animate(p: *Painter, m: paint.Motion) Allocator.Error!void {
        const value: zui.Motion = .{
            .property = switch (m.property) {
                inline else => |name| @field(zui.Property, @tagName(name)),
            },
            .to = m.to,
            .from = m.from,
            .delay_ms = m.delay_ms,
            .duration_ms = @floatCast(paint.spanOf(m.transition)),
            .curve = paint.curveOf(m.transition),
            .repeat = m.repeat,
            .alternate = m.alternate,
        };
        return p.scene.animate(m.tag, value, m.at_ns);
    }

    pub fn group(
        p: *Painter,
        tag: u32,
        clip_rect: ?Rect,
        clip_round: f32,
        pivot: [6]f32,
        exit: ?Transition,
    ) void {
        p.settle();
        p.save();
        const level = &p.levels[p.top];
        if (level.home == 0) level.home = tag;
        if (clip_rect) |rect| {
            p.put(.{ .push = .{ .group = .{ .clip = .{ .rect = rect, .radius = clip_round } } } });
        }
        const moved = pivot[4] != 0 or pivot[5] != 0;
        const quiet = p.still or p.access.reduce_motion;
        const fade: ?zui.Motion = if (quiet) null else if (exit) |given| .{
            .property = .opacity,
            .to = .{ 0, 0 },
            .duration_ms = @floatCast(paint.spanOf(given)),
            .curve = paint.curveOf(given),
        } else null;
        p.put(.{ .push = .{ .tag = tag, .group = .{ .transform = pivot, .exit = fade } } });
        const back: [6]f32 = .{ 1, 0, 0, 1, -pivot[4], -pivot[5] };
        if (moved) p.put(.{ .push = .{ .group = .{ .transform = back } } });
        level.pushed += 1 + @as(u32, @intFromBool(clip_rect != null)) + @intFromBool(moved);
    }

    pub fn gpuTime(p: *Painter) u64 {
        return p.canvas.gpuTime();
    }

    pub fn drawn(p: *const Painter) bool {
        return p.shown.drawn or !(p.dirty or p.shown.more);
    }

    pub fn counts(p: *const Painter) [2]u32 {
        return .{ p.shown.instances, p.shown.draws };
    }

    pub fn pending(p: *const Painter) bool {
        for (p.waiting.items) |entry| if (!entry.sent) return true;
        return false;
    }

    pub fn lateKeys(p: *Painter, out: [][]const u8) usize {
        var at = p.waiting.items.len;
        while (at > 0) {
            at -= 1;
            if (!p.waiting.items[at].sent) continue;
            p.gpa.free(p.waiting.items[at].key);
            _ = p.waiting.swapRemove(at);
        }
        var count: usize = 0;
        for (p.waiting.items) |*entry| {
            if (count == out.len) break;
            entry.sent = true;
            out[count] = entry.key;
            count += 1;
        }
        return count;
    }

    fn fail(p: *Painter) void {
        p.scene.failed = true;
    }

    fn put(p: *Painter, op: Op) void {
        const arena = p.arena.allocator();
        if (p.depth > 0) return p.layers[p.depth - 1].append(arena, op) catch p.fail();
        switch (op) {
            .item => |one| {
                work[13] += @intFromBool(one.value == .path);
                p.scene.item(one.tag, one.value);
            },
            .push => |value| p.scene.push(value.tag, value.group),
            .pop => p.scene.pop(),
        }
    }

    fn settle(p: *Painter) void {
        while (p.loose != 0) : (p.loose &= p.loose - 1) {
            const level = &p.levels[@ctz(p.loose)];
            p.put(.{ .push = .{ .group = level.pending } });
            level.pushed += 1;
            level.pending = .{};
        }
    }

    fn emit(p: *Painter, value: zui.Item) void {
        p.settle();
        const tag = if (p.ease == null) 0 else p.tag +% p.count;
        p.count +%= 1;
        p.put(.{ .item = .{ .tag = tag, .value = value } });
    }

    pub fn eased(p: *Painter, tag: zui.Tag, transition: ?types.Transition) void {
        const given = transition orelse {
            p.ease = null;
            return;
        };
        p.tag = tag;
        p.count = 0;
        const dur: f32 = @floatCast(paint.spanOf(given));
        const quiet = p.still or p.access.reduce_motion;
        p.ease = if (quiet) null else .{ .duration_ms = dur, .curve = paint.curveOf(given) };
    }

    fn release(p: *Painter) void {
        const level = &p.levels[p.top];
        const bit = @as(u64, 1) << @intCast(p.top);
        if (p.loose & bit != 0) level.pending = .{};
        p.loose &= ~bit;
        while (level.pushed > 0) : (level.pushed -= 1) p.put(.pop);
    }

    pub fn save(p: *Painter) void {
        if (p.top + 1 >= p.levels.len) return;
        const from = &p.levels[p.top];
        p.top += 1;
        const level = &p.levels[p.top];
        level.scale = from.scale;
        level.offset = from.offset;
        level.view = from.view;
        level.home = from.home;
    }

    pub fn restore(p: *Painter) void {
        if (p.top == 0) return;
        p.release();
        p.top -= 1;
    }

    pub fn transform(p: *Painter, offset: [2]f32, scale: [2]f32) void {
        if (offset[0] == 0 and offset[1] == 0 and scale[0] == 1 and scale[1] == 1) return;
        const level = &p.levels[p.top];
        if (level.pending.clip != null or !std.mem.eql(f32, &level.pending.transform, &identity)) {
            p.settle();
        }
        level.pending.transform = .{ scale[0], 0, 0, scale[1], offset[0], offset[1] };
        p.loose |= @as(u64, 1) << @intCast(p.top);
        if (!p.trace) return;
        level.offset += level.scale * @as(@Vector(2, f32), offset);
        level.scale *= @as(@Vector(2, f32), scale);
    }

    pub fn clip(p: *Painter, rect: Rect, radius: f32) void {
        const level = &p.levels[p.top];
        if (level.pending.clip != null) p.settle();
        level.pending.clip = .{ .rect = rect, .radius = radius };
        p.loose |= @as(u64, 1) << @intCast(p.top);
        if (p.trace) level.view = seen(level.*, rect);
    }

    pub fn lean(p: *Painter, matrix: [6]f32, sheet: ?Rect, tone: [2]f32) void {
        p.settle();
        const cut: ?zui.Clip = if (sheet) |rect| .{ .rect = rect } else null;
        p.put(.{ .push = .{ .group = .{ .transform = matrix, .clip = cut, .tone = tone } } });
        p.levels[p.top].pushed += 1;
    }

    pub fn opacity(p: *Painter, alpha: f32) void {
        if (alpha >= 1) return;
        const level = &p.levels[p.top];
        level.pending.alpha *= std.math.clamp(alpha, 0, 1);
        p.loose |= @as(u64, 1) << @intCast(p.top);
    }

    pub fn layerBegin(p: *Painter, rect: Rect, radius: f32, tone: [2]f32) void {
        if (p.depth == layer_limit) {
            p.lost += 1;
            return;
        }
        p.settle();
        p.save();
        p.bounds[p.depth] = rect;
        p.rounds[p.depth] = radius;
        p.tones[p.depth] = tone;
        p.layers[p.depth].clearRetainingCapacity();
        p.depth += 1;
    }

    pub fn layerEnd(p: *Painter, fade: [4]f32, blur: f32, backdrop_blur: f32) void {
        p.layerClose(fade, blur, backdrop_blur, false);
    }

    pub fn leafEnd(p: *Painter, fade: [4]f32) void {
        p.layerClose(fade, 0, 0, true);
    }

    fn layerClose(p: *Painter, fade: [4]f32, blur: f32, backdrop_blur: f32, leaf: bool) void {
        if (p.lost > 0) {
            p.lost -= 1;
            return;
        }
        if (p.depth == 0) return;
        p.restore();
        p.depth -= 1;
        const recorded = p.layers[p.depth].items;
        const edge: zui.Clip = .{ .rect = p.bounds[p.depth], .radius = p.rounds[p.depth] };
        const tone = p.tones[p.depth];
        const has_fade = @reduce(.Max, @as(@Vector(4, f32), fade)) > 0;
        const layered = blur > 0 or has_fade or backdrop_blur > 0;
        const alone = if (leaf) onlyPicture(recorded, edge.rect) else null;
        if (alone) |one| one.fade = fade;
        const layer: zui.Group = .{
            .clip = edge,
            .fade = if (has_fade and alone == null) fade else null,
            .blur = blur,
            .backdrop_blur = backdrop_blur,
            .tone = tone,
        };
        const toned: zui.Group = .{ .tone = tone };
        p.put(.{ .push = .{ .group = if (layered) layer else toned } });
        for (recorded) |op| p.put(op);
        p.put(.pop);
    }

    fn box(p: *Painter, rect: Rect, radii: Radii, f: zui.Fill, edge: ?zui.Edge) void {
        const r = @max(radii, square);
        p.emit(.{ .box = .{ .rect = rect, .radii = r, .fill = f, .edge = edge, .ease = p.ease } });
    }

    pub fn fill(p: *Painter, rect: Rect, radii: Radii, color: Color) void {
        if (rect.w <= 0 or rect.h <= 0) return;
        p.box(rect, radii, .{ .color = color }, null);
    }

    pub fn outline(p: *Painter, rect: Rect, radii: Radii, color: Color, width: f32) void {
        if (width <= 0 or rect.w <= width or rect.h <= width) return;
        p.box(rect, radii, .{ .color = .{ 0, 0, 0, 0 } }, .{ .color = color, .width = width });
    }

    pub fn gradient(p: *Painter, rect: Rect, radii: Radii, value: types.Gradient) void {
        const list = switch (value) {
            inline else => |shape| shape.stops,
        };
        if (rect.w <= 0 or rect.h <= 0 or list.len == 0) return;
        const out = p.arena.allocator().alloc(zui.Stop, list.len) catch return p.fail();
        for (out, list) |*o, s| o.* = .{ .color = s.color, .position = s.position * 0.01 };
        const hundredth: @Vector(2, f32) = @splat(0.01);
        const shade: zui.Gradient = switch (value) {
            .linear => |line| .{ .linear = .{ .angle_degrees = line.angle_degrees, .stops = out } },
            .radial => |disc| .{ .radial = .{
                .center = @as(@Vector(2, f32), disc.center) * hundredth,
                .radius = @as(@Vector(2, f32), disc.radius) * hundredth,
                .stops = out,
            } },
        };
        p.box(rect, radii, .{ .gradient = shade }, null);
    }

    pub fn shadow(p: *Painter, rect: Rect, radii: Radii, given: types.Shadow) void {
        var layers: [2]?types.Shadow = .{ null, given };
        inline for (@typeInfo(tokens.Shadows).@"struct".field_names) |name| {
            const dark: ?types.Shadow = @field(tokens.shadow.dark, name);
            if (dark != null and std.meta.eql(dark.?, given)) {
                layers[1] = @as(?types.Shadow, @field(p.look.shadows, name)) orelse return;
                if (@hasField(tokens.Layers, name)) layers[0] = @field(p.look.under, name);
            }
        }
        const r = @max(radii, square);
        for (layers) |layer| if (layer) |v| {
            const s: zui.Shadow = .{
                .color = v.color,
                .offset = v.offset,
                .blur = v.blur,
                .spread = v.spread,
            };
            p.emit(.{ .shadow = .{ .rect = rect, .radii = r, .shadow = s, .ease = p.ease } });
        };
    }

    pub fn polyline(
        p: *Painter,
        points: []const [2]f32,
        rect: Rect,
        color: Color,
        width: f32,
    ) void {
        if (points.len < 2 or width <= 0) return;
        const out = p.arena.allocator().alloc(Command, points.len) catch return p.fail();
        for (out, points, 0..) |*step, point, at| {
            const to = [2]f32{ rect.x + point[0] * rect.w, rect.y + point[1] * rect.h };
            step.* = if (at == 0) .{ .move = to } else .{ .line = to };
        }
        const line: zui.Path = .{ .commands = out, .stroke = .{ .width = width, .color = color } };
        p.emit(.{ .path = line });
    }

    pub fn symbol(p: *Painter, value: types.Symbol, rect: Rect, color: Color) void {
        const size = @min(rect.w, rect.h) * value.scale;
        if (size * p.scale < 1 or value.ops.len == 0 or value.grid <= 0) return;
        const unit = size / value.grid;
        const left = rect.x + (rect.w - size) / 2;
        const upper = rect.y + (rect.h - size) / 2;
        const early = p.icon_scale;
        defer p.icon_scale = early;
        p.icon_scale = early * unit;
        if (early == 0) {
            p.settle();
            p.put(.{ .push = .{ .group = .{ .transform = .{ unit, 0, 0, unit, left, upper } } } });
        }
        var list: std.ArrayList(Command) = .empty;
        const kind = value.id * 2 + @intFromBool(value.filled);
        var id: u64 = if (value.id != 0) kind * icon_ops + 1 else 0;
        var broken: u64 = 0;
        var width = value.stroke;
        for (value.ops) |entry| {
            const op, const n = entry;
            switch (op) {
                'w' => width = n[0],
                'f', 'p', 's', 'b' => {
                    if (broken == 0 or broken != id) {
                        p.flush(list.items, op, value.filled, color, id, width);
                    }
                    list = .empty;
                    if (id != 0) id += 1;
                    width = value.stroke;
                },
                else => command(p.arena.allocator(), &list, op, n) catch {
                    broken = if (id != 0) id else 1;
                    p.fail();
                },
            }
        }
        if (broken == 0 or broken != id) p.flush(list.items, 'p', value.filled, color, id, width);
        if (early == 0) p.put(.pop);
    }

    fn flush(p: *Painter, cs: []const Command, op: u8, on: bool, col: Color, id: u64, w: f32) void {
        const stroked = op != 'f';
        const painted = op == 'f' or op == 'b' or (op == 'p' and on);
        if (cs.len == 0 or !(stroked or painted)) return;
        const line: zui.Stroke = .{ .width = w, .color = col, .join = .round, .cap = .round };
        const fill_c: ?zui.Fill = if (painted) .{ .color = col } else null;
        const st: ?zui.Stroke = if (stroked) line else null;
        const line_of: zui.Path = .{ .id = id, .commands = cs, .fill = fill_c, .stroke = st };
        if (p.icon_scale == 0) return p.emit(.{ .path = line_of });
        const size: [2]f32 = @splat(p.icon_scale);
        const held = p.scene.textures;
        if (painted) _ = held.path(line_of, size, .fill, p.scene.index) catch null;
        if (stroked) _ = held.path(line_of, size, .stroke, p.scene.index) catch null;
    }

    pub fn glass(
        p: *Painter,
        rect: Rect,
        opt: *const glass_mod.Options,
        state: glass_mod.Interaction,
    ) void {
        if (comptime !features.active.glass) return;
        if (rect.w <= 0 or rect.h <= 0) return;
        const target = glass_mod.interactiveRect(rect, opt.*, state, p.access);
        const radii = glass_mod.interactiveRadii(opt.*, state, p.access);
        if (p.access.reduce_transparency) {
            const solid = glass_mod.fallbackSurface(p.access, p.theme.card, opt.tint);
            p.fill(target, radii, solid);
            return;
        }
        var resolved = glass_mod.toZuiGlass(opt.*, .{ target.w, target.h }, p.access, state);
        resolved.blur *= p.blur_scale;
        const arena = p.arena.allocator();
        if (resolved.panes.len > 0 and p.depth > 0) {
            resolved.panes = arena.dupe(zui.GlassPane, resolved.panes) catch return p.fail();
        }
        const ptr = arena.create(zui.Glass) catch return p.fail();
        ptr.* = resolved;
        p.settle();
        const clip_r = maxRadius(radii);
        p.put(.{ .push = .{ .group = .{
            .clip = .{ .rect = target, .radius = clip_r },
            .glass = ptr,
        } } });
        p.put(.pop);
    }

    pub fn progressiveBlur(
        p: *Painter,
        rect: Rect,
        opt: *const glass_mod.ProgressiveOptions,
    ) void {
        if (comptime !features.active.glass) return;
        if (rect.w <= 0 or rect.h <= 0) return;
        const radii: Radii = opt.corners orelse @splat(opt.radius);
        if (p.access.reduce_transparency) {
            if (opt.tint[3] > 0) {
                const solid = glass_mod.fallbackSurface(p.access, p.theme.card, opt.tint);
                p.fill(rect, radii, solid);
            }
            return;
        }
        var pb = glass_mod.toZuiProgressive(opt.*);
        pb.blur *= p.blur_scale;
        const ptr = p.arena.allocator().create(zui.ProgressiveBlur) catch return p.fail();
        ptr.* = pb;
        p.settle();
        p.put(.{ .push = .{ .group = .{
            .clip = .{ .rect = rect, .radius = maxRadius(radii) },
            .progressive_blur = ptr,
        } } });
        p.put(.pop);
    }

    pub fn themeWave(p: *Painter, rect: Rect, wave: *const zui.ThemeWave) void {
        if (comptime !features.active.glass) return;
        if (rect.w <= 0 or rect.h <= 0) return;
        const ptr = p.arena.allocator().create(zui.ThemeWave) catch return p.fail();
        ptr.* = wave.*;
        p.settle();
        p.put(.{ .push = .{ .group = .{
            .clip = .{ .rect = rect, .radius = maxRadius(wave.radii) },
            .theme_wave = ptr,
        } } });
        p.put(.pop);
    }

    pub fn layeredSymbol(p: *Painter, value: *const icons.LayeredSymbol, rect: Rect) void {
        if (rect.w <= 0 or rect.h <= 0 or value.layers.len == 0 or value.grid <= 0) return;
        const base_side = @min(rect.w, rect.h) * value.scale;
        if (base_side <= 0) return;
        const arena = p.arena.allocator();
        for (value.layers) |layer| {
            const alpha = layer.color[3] * std.math.clamp(layer.opacity, 0, 1);
            if (!(alpha > 0)) continue;
            const col: Color = .{ layer.color[0], layer.color[1], layer.color[2], alpha };
            const size = base_side * layer.scale;
            if (size * p.scale < 1) continue;
            const unit = size / value.grid;
            const left = rect.x + (rect.w - size) / 2 + layer.offset[0] * unit;
            const upper = rect.y + (rect.h - size) / 2 + layer.offset[1] * unit;
            if (layer.symbol) |raw_sym| {
                var sym = raw_sym;
                sym.scale = 1;
                if (layer.stroke_width > 0) sym.stroke = layer.stroke_width;
                if (layer.filled) sym.filled = true;
                p.symbol(sym, .{ .x = left, .y = upper, .w = size, .h = size }, col);
            }
            if (layer.commands.len > 0) {
                p.settle();
                p.put(.{ .push = .{ .group = .{
                    .transform = .{ unit, 0, 0, unit, left, upper },
                } } });
                const cmds = arena.dupe(Command, layer.commands) catch {
                    p.put(.pop);
                    p.fail();
                    return;
                };
                const fill_c: ?zui.Fill = if (layer.filled) .{ .color = col } else null;
                const stroke_c: ?zui.Stroke = if (layer.stroke_width > 0) .{
                    .width = layer.stroke_width,
                    .color = col,
                    .join = .round,
                    .cap = .round,
                } else null;
                if (fill_c != null or stroke_c != null) {
                    p.emit(.{ .path = .{
                        .commands = cmds,
                        .fill = fill_c,
                        .stroke = stroke_c,
                    } });
                }
                p.put(.pop);
            }
        }
    }

    pub fn paintEffects(
        p: *Painter,
        pt: *const types.Paint,
        rect: Rect,
        state: glass_mod.Interaction,
    ) void {
        if (comptime features.active.glass) {
            if (pt.glass) |gl| p.glass(rect, gl, state);
            if (pt.progressive_blur) |pb| p.progressiveBlur(rect, pb);
            if (pt.theme_wave) |tw| p.themeWave(rect, tw);
        }
        if (pt.layered_symbol) |ls| p.layeredSymbol(ls, rect);
    }

    pub fn pictureLoad(p: *Painter, key: []const u8, source: paint.Source) Allocator.Error!void {
        const image = switch (source) {
            .file => |path| pictures.fromFile(p.gpa, path),
            .bytes => |bytes| pictures.fromBytes(bytes),
            .pixels => |raw| pictures.fromPixels(raw.rgba, raw.width, raw.height, raw.row),
        } orelse return;
        return p.pictureAdopt(key, image);
    }

    pub fn pictureLoadFullRes(
        p: *Painter,
        key: []const u8,
        source: paint.Source,
        opts: zui.SurfaceOptions,
    ) Allocator.Error!void {
        const image = switch (source) {
            .file => |path| pictures.fromFileFullRes(p.gpa, path),
            .bytes => |bytes| pictures.fromBytesFullRes(bytes),
            .pixels => |raw| pictures.fromPixelsFullRes(raw.rgba, raw.width, raw.height, raw.row),
        } orelse return;
        return p.pictureAdoptFullRes(key, image, opts);
    }

    pub fn pictureAdopt(p: *Painter, key: []const u8, image: pictures.Image) Allocator.Error!void {
        const was = units.meter.enter(.picture);
        defer _ = units.meter.enter(was);
        const coded = image.block_levels != 0;
        try p.canvas.atlas.picture(key, .{
            .format = if (coded) .block else .rgba8,
            .width = image.width,
            .height = image.height,
            .levels = @max(1, image.block_levels),
            .bytes = image.data,
            .owner = if (image.borrowed) null else pictures.pages,
        });
        _ = p.canvas.pictureUse(key);
    }

    pub fn isShut(p: *const Painter, now_ns: u64) bool {
        const until_ns = p.covers_until_ns;
        return p.answers and p.left_ns != until_ns and now_ns >= until_ns +| cover_late_ns;
    }

    pub fn pictureRead(p: *Painter, key: []const u8, path: []const u8) bool {
        const from_ns = units.clock(.MONOTONIC);
        const most_ns: u64 = if (p.answers) cover_wait_ns else cover_wait_ns / 3;
        if (p.isShut(from_ns) or from_ns -| p.begun_ns >= most_ns) return false;
        const found = pictures.BlockFile.find(p.gpa, path);
        const found_ns = units.parts.wait(from_ns, .cover_open, 0);
        const file = found orelse return false;
        defer file.end();
        const size = [2]u32{ file.shape.width, file.shape.height };
        const made = p.canvas.pictureRead(key, size, file.shape.levels, file) catch false;
        _ = units.parts.wait(found_ns, .cover_copy, 0);
        if (!made) return false;
        work[3] += units.clock(.MONOTONIC) -| from_ns;
        return true;
    }

    pub fn pictureAdoptFullRes(
        p: *Painter,
        key: []const u8,
        image: pictures.Image,
        opts: zui.SurfaceOptions,
    ) Allocator.Error!void {
        const plain = (comptime !features.active.surfaces) or image.block_levels != 0;
        if (plain) return p.pictureAdopt(key, image);
        const was = units.meter.enter(.picture);
        defer _ = units.meter.enter(was);
        defer image.release();
        return p.canvas.pictureFullRes(key, .{
            .format = .rgba8,
            .width = image.width,
            .height = image.height,
            .bytes = image.data,
        }, opts);
    }

    pub fn pictureSize(p: *const Painter, key: []const u8) ?[2]u32 {
        return p.canvas.atlas.pictureSize(key);
    }

    pub fn picture(
        p: *Painter,
        keys: []const u8,
        dest: Rect,
        fit: paint.Fit,
        radii: Radii,
        alpha: f32,
        flip_y: bool,
    ) bool {
        var rest = std.mem.splitScalar(u8, keys, 0);
        var key = rest.first();
        if (dest.w <= 0 or dest.h <= 0) return p.canvas.atlas.pictureSize(key) != null;
        const sends = units.parts.due_ns != 0 and p.canvas.atlas.textures.uploads.items.len != 0;
        const from_ns = if (sends) units.clock(.MONOTONIC) else 0;
        const held = p.canvas.pictureUse(key) != null;
        if (sends) _ = units.parts.wait(from_ns, .cover_upload, 0);
        const ready = held or p.other(&rest, &key, dest);
        if (ready) p.canvas.atlas.textures.keep(key, p.levels[p.top].home);
        p.watch(keys, dest, ready);
        work[6] += 1;
        if (p.trace) p.tracePicture(key, dest, ready);
        const arena = p.arena.allocator();
        var owned = key;
        if (p.depth > 0) owned = arena.dupe(u8, key) catch {
            p.fail();
            return ready;
        };
        p.emit(.{ .picture = .{
            .key = owned,
            .rect = dest,
            .fit = switch (fit) {
                inline else => |tag| @field(zui.Fit, @tagName(tag)),
            },
            .radii = @max(radii, square),
            .alpha = alpha,
            .flip_y = flip_y,
        } });
        return ready;
    }

    fn other(
        p: *Painter,
        rest: *std.mem.SplitIterator(u8, .scalar),
        key: *[]const u8,
        dest: Rect,
    ) bool {
        const was = units.meter.enter(.picture);
        defer _ = units.meter.enter(was);
        const from_ns = units.clock(.MONOTONIC);
        defer work[5] += units.clock(.MONOTONIC) -| from_ns;
        while (!p.claim(key.*, dest)) {
            if (p.canvas.atlas.pictureSize(key.*) != null) p.late(key.*) else p.miss(key.*);
            key.* = rest.next() orelse return false;
            if (p.canvas.pictureUse(key.*) != null) return true;
            if (!p.beyond and p.pictureRead(key.*, key.*)) return true;
        }
        return true;
    }

    fn claim(p: *Painter, key: []const u8, dest: Rect) bool {
        const q, const to = p.covers orelse return false;
        const uploads = p.canvas.atlas.textures.uploads.items;
        for (uploads) |u| if (u.key != null and !u.immediate) return false;
        const from_ns = units.clock(.MONOTONIC);
        const made = q.made.load(.monotonic);
        const got = q.claim(to, key, if (p.beyond) 0 else p.covers_until_ns);
        const waited_us = (units.clock(.MONOTONIC) -| from_ns) / std.time.ns_per_us;
        if (waited_us > 200) {
            const early: ?bool = if (got) |ask| ask.pushed_ns < p.begun_ns else null;
            const line = "paint waited {d} us for {d} covers, asked for before the paint {?}, " ++
                "at {d:.0} {d:.0} with {d:.0} by {d:.0}";
            const at = seen(p.levels[p.top], dest);
            const count = q.made.load(.monotonic) -% made;
            const values = .{ waited_us, count, early, at[0], at[1], dest.w, dest.h };
            std.log.scoped(.app).info(line, values);
        }
        var ask = got orelse return false;
        p.pictureAdopt(key, ask.image.?) catch {};
        ask.image = null;
        q.free(ask);
        p.late(key);
        return p.canvas.pictureUse(key) != null;
    }

    fn miss(p: *Painter, key: []const u8) void {
        const list = &p.absent[0];
        if (list.count == list.keys.len) return;
        list.keys[list.count] = paint.decoder.hashOf(key);
        list.count += 1;
    }

    fn watch(p: *Painter, keys: []const u8, dest: Rect, ready: bool) void {
        const now, const was = .{ &p.lost_covers[0], &p.lost_covers[1] };
        if (p.beyond or p.ahead or (ready and p.begun_ns -| was.first_ns < lost_ns)) return;
        const shown = seen(p.levels[p.top], dest);
        if (shown[2] <= shown[0] or shown[3] <= shown[1]) return;
        const hash = paint.decoder.hashOf(keys);
        const at = std.mem.findScalar(u64, was.keys[0..was.count], hash);
        var since_ns = if (at) |index| was.since_ns[index] else p.begun_ns;
        const open_ns = p.begun_ns -| since_ns;
        if (open_ns >= lost_ns and !now.told) {
            const line = "cover {s} in view had no picture for {d} us, step {t}";
            const name = std.mem.sliceTo(keys, 0);
            const values = .{ name, open_ns / std.time.ns_per_us, p.stepOf(keys, ready) };
            std.log.scoped(.app).info(line, values);
            now.told = true;
            since_ns = std.math.maxInt(u64);
        }
        if (ready or now.count == now.keys.len) return;
        now.keys[now.count], now.since_ns[now.count] = .{ hash, since_ns };
        now.first_ns = @min(now.first_ns, since_ns);
        now.count += 1;
    }

    fn stepOf(p: *const Painter, keys: []const u8, ready: bool) paint.decoder.Step {
        var best: paint.decoder.Step = if (ready) .drawn else .not_asked;
        var each = std.mem.splitScalar(u8, keys, 0);
        while (each.next()) |key| {
            const hash = paint.decoder.hashOf(key);
            const asked = if (p.covers) |held| held[0].step(held[1], hash) else .not_asked;
            const kept = p.canvas.atlas.pictureSize(key) != null;
            const found: paint.decoder.Step = if (kept) .uploading else asked;
            if (@intFromEnum(found) > @intFromEnum(best)) best = found;
        }
        return best;
    }

    pub fn follow(p: *Painter, q: *paint.decoder.Queue, to: loop.WakerRef) void {
        p.covers = .{ q, to };
        if (!p.counted) return;
        p.counted = false;
        const now, const was = .{ &p.absent[0], &p.absent[1] };
        const known = if (now.count == now.keys.len) 0 else was.count;
        if (known + now.count > 0) q.follow(to, was.keys[0..known], now.keys[0..now.count]);
        std.mem.swap(Absent, now, was);
        const lost = &p.lost_covers;
        if (lost[0].count + lost[1].count > 0) std.mem.swap(Lost, &lost[0], &lost[1]);
    }

    fn late(p: *Painter, key: []const u8) void {
        for (p.waiting.items) |*entry| if (std.mem.eql(u8, entry.key, key)) {
            entry.sent = false;
            return;
        };
        const owned = p.gpa.dupe(u8, key) catch return p.fail();
        p.waiting.append(p.gpa, .{ .key = owned }) catch {
            p.gpa.free(owned);
            p.fail();
        };
    }

    fn tracePicture(p: *const Painter, key: []const u8, dest: Rect, ready: bool) void {
        const level = p.levels[p.top];
        const shown = seen(level, dest);
        if (shown[2] <= shown[0] or shown[3] <= shown[1]) return;
        const was = units.meter.enter(.trace);
        defer _ = units.meter.enter(was);
        const unit = p.scale;
        const full = level.scale[0] * dest.w * level.scale[1] * dest.h * unit * unit;
        const size = .{ (shown[2] - shown[0]) * unit, (shown[3] - shown[1]) * unit, full };
        const origin = .{ shown[0] * unit, shown[1] * unit };
        const values = .{ std.hash.Wyhash.hash(0, key), @intFromBool(ready) } ++ origin;
        const format = "picture\t{x}\t{d}\t{d:.2},{d:.2},{d:.0},{d:.0}\t{d:.0}\n";
        std.debug.print(format, values ++ size);
    }

    fn tracePresent(p: *const Painter) void {
        const was = units.meter.enter(.trace);
        defer _ = units.meter.enter(was);
        std.debug.print("present\t{d}", .{units.clock(.MONOTONIC)});
        for (p.shown.rects) |rect| {
            std.debug.print("\t{d},{d},{d},{d}", .{ rect.x, rect.y, rect.w, rect.h });
        }
        std.debug.print("\n", .{});
    }

    pub fn pictureTrim(p: *Painter) void {
        const limits = p.canvas.atlas.textures.limits orelse return;
        p.canvas.pictureTrim(limits[0] + limits[1]);
        p.canvas.target.send() catch |err| std.log.warn("the picture copies wait: {t}", .{err});
    }

    pub fn writeMemory(p: *Painter, w: *std.Io.Writer, due: bool) std.Io.Writer.Error!bool {
        const c = p.canvas;
        const now = c.memory();
        const mib: u64 = 1 << 20;
        var parked: u64 = 0;
        for (c.atlas.parked.items) |item| parked += item.image.footprint;
        var moved = due or @max(parked, p.parked) - @min(parked, p.parked) >= mib;
        inline for (@typeInfo(zui.Memory).@"struct".field_names) |name| {
            const a: u64 = @field(now, name);
            const b: u64 = @field(p.held, name);
            moved = moved or @max(a, b) - @min(a, b) >= mib;
        }
        if (!moved) return false;
        p.held = now;
        p.parked = parked;
        try w.print("memory\t{d}", .{units.clock(.MONOTONIC)});
        try units.writeFields(w, now);
        var retired: usize = 0;
        for (&c.target.slots) |*slot| retired += slot.retired.items.len;
        const tally = .{ parked, retired, c.layers.items.len };
        try w.print("\tparked={d}\tretired={d}\tlayer_count={d}", tally);
        for (&c.stores, 0..) |*store, at| {
            try w.print("\tstore{d}={d}", .{ at, store.buffer.footprint });
        }
        for (&c.target.slots, 0..) |*slot, at| {
            try w.print("\tstaging{d}={d}", .{ at, slot.staging.footprint });
        }
        for (c.largest(), 0..) |layer, at| {
            try w.print("\tlayer{d}={x}", .{ at, layer.tag });
            for (layer.box) |side| try w.print(",{d}", .{side});
            const size = .{ layer.image.width, layer.image.height, layer.held() };
            try w.print(",{d},{d},{d}", size);
        }
        return true;
    }

    pub fn fitScene(s: *zui.Scene, quiet: bool) Allocator.Error!void {
        const least: usize = if (quiet) keep_bytes / 4 else keep_bytes;
        const share: usize = if (quiet) 4 else 1;
        inline for (@typeInfo(@TypeOf(s.now)).@"struct".field_names) |name| {
            const now = &@field(s.now, name);
            const before = &@field(s.before, name);
            const need = now.items.len + now.items.len / share;
            const room = @max(need, least / @sizeOf(@TypeOf(now.items[0])));
            try fitList(s.gpa, before, room, false);
            try fitList(s.gpa, now, room, true);
        }
        const spare = least / @sizeOf(@TypeOf(s.going.items[0]));
        const eased_room = @max(2 * s.now.eased.items.len, spare);
        try fitList(s.gpa, &s.passing, eased_room, false);
        try fitList(s.gpa, &s.going, eased_room, true);
        inline for (.{ &s.owned, &s.sent, &s.damage }) |list| {
            const room = @max(2 * list.items.len, least / @sizeOf(@TypeOf(list.items[0])));
            try fitList(s.gpa, list, room, true);
        }
    }

    pub fn maskCreate(p: *Painter, width: u32, height: u32, colored: bool) ?u32 {
        std.debug.assert(width == zui.glyph_side and height == zui.glyph_side);
        return p.canvas.atlas.glyphPage(colored);
    }

    pub fn maskUpdate(
        p: *Painter,
        mask: u32,
        x: u32,
        y: u32,
        width: u32,
        height: u32,
        pixels: []const u8,
        row: u32,
    ) void {
        p.canvas.atlas.glyphUpdate(mask, x, y, width, height, pixels, row);
    }

    pub fn maskDelete(p: *Painter, mask: u32) void {
        p.canvas.atlas.glyphDrop(mask);
    }

    pub fn masks(p: *Painter, mask: u32, quads: []const paint.Quad, color: Color) void {
        const arena = p.arena.allocator();
        const out = if (p.depth == 0) quads else arena.dupe(zui.Quad, quads) catch return p.fail();
        p.emit(.{ .glyphs = .{ .page = mask, .quads = out, .color = color } });
    }
};

fn maxRadius(radii: [4]f32) f32 {
    return @max(@max(radii[0], radii[1]), @max(radii[2], radii[3]));
}

fn seen(level: Level, rect: Rect) [4]f32 {
    const s = level.scale;
    const o = level.offset;
    const l = o[0] + s[0] * rect.x;
    const u = o[1] + s[1] * rect.y;
    const box: @Vector(4, f32) = .{ l, u, l + s[0] * rect.w, u + s[1] * rect.h };
    const v: @Vector(4, f32) = level.view;
    const lo = @max(box, v);
    const hi = @min(box, v);
    return .{ lo[0], lo[1], hi[2], hi[3] };
}

fn extent(size: window.Size, zoom: f32) zui.Size {
    const pixels = size.pixels();
    return .{ .width = pixels.width, .height = pixels.height, .scale = pixels.scale * zoom };
}

fn command(gpa: Allocator, list: *std.ArrayList(Command), op: u8, n: [6]f32) !void {
    const at = [2]f32{ n[0], n[1] };
    switch (op) {
        'm' => try list.append(gpa, .{ .move = at }),
        'l' => try list.append(gpa, .{ .line = at }),
        'c' => try list.append(gpa, .{ .cubic = .{ at, .{ n[2], n[3] }, .{ n[4], n[5] } } }),
        'a' => try list.append(gpa, .{ .arc = .{
            .center = at,
            .radius = n[2],
            .from = n[3],
            .to = n[4],
            .clockwise = n[5] == 1,
        } }),
        'o' => try ellipse(gpa, list, at, .{ n[2], n[2] }),
        'e' => try ellipse(gpa, list, at, .{ n[2], n[3] }),
        'r' => try rounded(gpa, list, n),
        'z' => try list.append(gpa, .close),
        else => {},
    }
}

fn ellipse(gpa: Allocator, list: *std.ArrayList(Command), c: [2]f32, r: [2]f32) !void {
    const kx = r[0] * kappa;
    const ky = r[1] * kappa;
    const left = c[0] - r[0];
    const right = c[0] + r[0];
    const upper = c[1] - r[1];
    const lower = c[1] + r[1];
    try list.appendSlice(gpa, &.{
        .{ .move = .{ left, c[1] } },
        .{ .cubic = .{ .{ left, c[1] + ky }, .{ c[0] - kx, lower }, .{ c[0], lower } } },
        .{ .cubic = .{ .{ c[0] + kx, lower }, .{ right, c[1] + ky }, .{ right, c[1] } } },
        .{ .cubic = .{ .{ right, c[1] - ky }, .{ c[0] + kx, upper }, .{ c[0], upper } } },
        .{ .cubic = .{ .{ c[0] - kx, upper }, .{ left, c[1] - ky }, .{ left, c[1] } } },
        .close,
    });
}

fn rounded(gpa: Allocator, list: *std.ArrayList(Command), n: [6]f32) !void {
    const x, const y, const w, const h = .{ n[0], n[1], n[2], n[3] };
    const r = @min(n[4], w / 2, h / 2);
    const k = r * (1 - kappa);
    try list.appendSlice(gpa, &.{
        .{ .move = .{ x, y + r } },
        .{ .line = .{ x, y + h - r } },
        .{ .cubic = .{ .{ x, y + h - k }, .{ x + k, y + h }, .{ x + r, y + h } } },
        .{ .line = .{ x + w - r, y + h } },
        .{ .cubic = .{ .{ x + w - k, y + h }, .{ x + w, y + h - k }, .{ x + w, y + h - r } } },
        .{ .line = .{ x + w, y + r } },
        .{ .cubic = .{ .{ x + w, y + k }, .{ x + w - k, y }, .{ x + w - r, y } } },
        .{ .line = .{ x + r, y } },
        .{ .cubic = .{ .{ x + k, y }, .{ x, y + k }, .{ x, y + r } } },
        .close,
    });
}

fn onlyPicture(ops: []Op, rect: Rect) ?*@FieldType(zui.Item, "picture") {
    var found: ?*@FieldType(zui.Item, "picture") = null;
    for (ops) |*op| switch (op.*) {
        .item => |*one| {
            if (found != null or one.value != .picture) return null;
            found = &one.value.picture;
        },
        .push => |one| {
            const g = one.group;
            if (g.glass != null or g.progressive_blur != null or g.theme_wave != null) return null;
        },
        .pop => {},
    };
    const sole = found orelse return null;
    return if (sole.fit != .contain and std.meta.eql(sole.rect, rect)) sole else null;
}

fn fitList(gpa: Allocator, list: anytype, room: usize, live: bool) Allocator.Error!void {
    if (list.capacity <= @TypeOf(list.*).growCapacity(room)) return;
    var next = try @TypeOf(list.*).initCapacity(gpa, room);
    if (live) for (list.items) |item| next.appendAssumeCapacity(item);
    list.deinit(gpa);
    list.* = next;
}

test "a resize event damages the window only when the size, the scale or the zoom changed" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 400, .height = 100, .scale = 1 });
    const target = canvas.target;
    var painter: Painter = .{
        .gpa = std.testing.allocator,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(std.testing.allocator),
        .trace = false,
    };
    for ([_]f32{ 1, 1, 2, 2 }, [_]usize{ 1, 0, 1, 0 }) |zoom, count| {
        target.damaged = 0;
        painter.zoom = zoom;
        painter.resize(.{ .width = 400, .height = 100, .scale = 1 });
        try std.testing.expectEqual(count, target.damaged);
        try std.testing.expect(!target.whole);
    }
}

test "a frame with no change does not reach the canvas" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const canvas = try fixtures.canvas(heap.allocator(), .{ .width = 9, .height = 9, .scale = 1 });
    var painter: Painter = .{
        .gpa = std.testing.allocator,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(std.testing.allocator),
        .trace = false,
    };
    painter.cleared = painter.ground();
    painter.show();
    try std.testing.expect(painter.drawn() and !painter.shown.drawn);
    const x = &canvas.atlas.textures;
    try std.testing.expectEqual(0, x.frame);
    const never = std.math.maxInt(u64);
    painter.shown.more = true;
    painter.fade = .{ .until_ns = never, .mark = fades.markOf(canvas) };
    painter.show();
    try std.testing.expect(painter.drawn() and !painter.moving() and !painter.shown.drawn);
    try std.testing.expect(painter.shown.step_ns != never and !painter.holds(never));
    painter.tick_ns, painter.fade.?.until_ns = .{ 5, 9 };
    painter.show();
    try std.testing.expectEqual(4, painter.shown.step_ns);
    try std.testing.expectEqual(0, x.frame);
    painter.fade, painter.shown.step_ns = .{ null, never };
    x.running = true;
    x.uploaded = 1 << 20;
    try std.testing.expect(!painter.spent(1 << 20) and !painter.unchanged());
    try std.testing.expect(painter.spent((1 << 20) + 1));
    x.running = false;
    try std.testing.expect(!painter.spent((1 << 20) + 1) and painter.unchanged());
    painter.turns = true;
    try std.testing.expect(!painter.unchanged());
    painter.turns = false;
    canvas.damage(.{ .w = 4, .h = 4 });
    try std.testing.expect(!painter.unchanged());
    painter.ahead = true;
    painter.show();
    try std.testing.expectEqual(0, x.frame);
    try std.testing.expect(canvas.target.changed());
}

test "a picture belongs to the outermost group that draws it" {
    const gpa = std.testing.allocator;
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const canvas = try fixtures.canvas(heap.allocator(), .{ .width = 1, .height = 1, .scale = 1 });
    const atlas = canvas.atlas;
    var painter: Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(gpa),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    const pixel = [_]u8{ 9, 9, 9, 255 };
    for ([_][]const u8{ "page", "shell" }) |key| {
        const one: zui.Pixels = .{ .format = .rgba8, .width = 1, .height = 1, .bytes = &pixel };
        try atlas.textures.store(key, one, false);
        atlas.textures.pictures.getPtr(key).?.ready = true;
    }
    const rect: Rect = .{ .w = 10, .h = 10 };
    painter.group(7, null, 0, identity, null);
    painter.group(8, null, 0, identity, null);
    try std.testing.expect(painter.picture("page", rect, .cover, square, 1, false));
    painter.restore();
    painter.restore();
    try std.testing.expect(painter.picture("shell", rect, .cover, square, 1, false));
    try std.testing.expectEqual(7, atlas.textures.pictures.get("page").?.home);
    try std.testing.expectEqual(0, atlas.textures.pictures.get("shell").?.home);
    for ([_]u64{ 1, lost_ns, lost_ns + 1 }, [_]bool{ false, false, true }) |now_ns, told| {
        painter.lost_covers[0] = .{};
        painter.begun_ns = now_ns;
        try std.testing.expect(!painter.picture("gone", rect, .cover, square, 1, false));
        try std.testing.expectEqual(told, painter.lost_covers[0].told);
        std.mem.swap(Lost, &painter.lost_covers[0], &painter.lost_covers[1]);
    }
}

test "a rest after one build of a small page frees the blocks of a larger page" {
    const Textures = @typeInfo(@FieldType(zui.Scene, "textures")).pointer.child;
    var textures = try Textures.init(std.testing.allocator);
    defer textures.deinit();
    var counted: std.testing.FailingAllocator = .init(std.testing.allocator, .{});
    var scene: zui.Scene = .init(counted.allocator(), &textures, 0);
    defer scene.deinit();
    var plain: zui.Scene = .init(std.testing.allocator, &textures, 1);
    defer plain.deinit();
    const pages = [_]u32{ 6000, 6000, 100, 100, 6000, 100, 100, 3000, 1500, 3000, 1500, 3000 };
    const builds = [_]u32{ 2, 2, 1, 1000, 1, 1, 2, 2, 1, 1, 3, 3 };
    const calls = [_]?usize{ null, 0, 6, 0, null, 3, 0, null, 0, 0, 0, 0 };
    for (0..24) |step| {
        const at = if (step < 8) step else 8 + step % 4;
        const before = counted.allocations + counted.resize_index;
        const freed = counted.deallocations;
        const same = scene.now.items.items.len == pages[at];
        for ([_]*zui.Scene{ &scene, &plain }) |s| s.damage.clearRetainingCapacity();
        for (0..builds[at]) |_| {
            for ([_]*zui.Scene{ &scene, &plain }) |s| {
                s.begin();
                for (0..pages[at]) |row| {
                    const rect: Rect = .{ .x = @floatFromInt(row * 20), .w = 10, .h = 10 };
                    s.push(0, .{});
                    s.item(0, .{ .box = .{ .rect = rect, .fill = .{ .color = @splat(1) } } });
                    s.pop();
                }
                s.end();
            }
            try Painter.fitScene(&scene, false);
        }
        const made = counted.allocations + counted.resize_index - before;
        const frees = counted.deallocations - freed;
        if (calls[at]) |n| try std.testing.expectEqual([2]usize{ n, n }, [2]usize{ made, frees });
        try std.testing.expect(made > 0 or calls[at] != null);
        const left = counted.allocated_bytes - counted.freed_bytes;
        try std.testing.expect((calls[at] orelse 0) == 0 or left < 8 * keep_bytes);
        const quiet = !same or scene.damage.items.len == 0;
        try std.testing.expect(quiet and !scene.failed and !scene.whole);
        try std.testing.expectEqualDeep(plain.damage.items, scene.damage.items);
        inline for (.{ "items", "nodes", "instances", "chunks" }) |name| {
            const want = @field(plain.now, name);
            const got = @field(scene.now, name);
            try std.testing.expectEqualDeep(want.items, got.items);
        }
    }
    for (0..2) |_| {
        scene.begin();
        const rect: Rect = .{ .w = 1, .h = 1 };
        scene.item(0, .{ .box = .{ .rect = rect, .fill = .{ .color = @splat(1) } } });
        scene.end();
        try Painter.fitScene(&scene, false);
    }
    const held = counted.allocated_bytes - counted.freed_bytes;
    try Painter.fitScene(&scene, true);
    try std.testing.expect(counted.allocated_bytes - counted.freed_bytes < held);
    try std.testing.expectEqual(1, scene.now.items.items.len);
}

test "painter glass respects reduce_transparency, progressiveBlur, themeWave, and layeredSymbol" {
    var painter: Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();

    const rect: Rect = .{ .x = 10, .y = 20, .w = 200, .h = 80 };
    const gl_opt: glass_mod.Options = .{ .radius = 14, .tint = .{ 0.1, 0.2, 0.3, 0.4 } };
    const pb_opt: glass_mod.ProgressiveOptions = .{ .blur = 12, .radius = 8 };
    const tw_opt: zui.ThemeWave = .{ .center = .{ 100, 40 }, .radius = 60 };
    const cmds = [_]Command{ .{ .move = .{ 2, 2 } }, .{ .line = .{ 14, 14 } } };
    const layers = [_]icons.SymbolLayer{
        .{
            .symbol = icons.symbol(.check, 1, false),
            .color = .{ 0.2, 0.8, 0.4, 1 },
            .opacity = 0.8,
            .scale = 1,
        },
        .{
            .commands = &cmds,
            .color = .{ 1, 0.5, 0, 1 },
            .opacity = 0.5,
            .offset = .{ 1, -1 },
            .filled = false,
            .stroke_width = 2,
        },
    };
    const lsym: icons.LayeredSymbol = .{ .layers = &layers };
    const pt: types.Paint = .{
        .glass = &gl_opt,
        .progressive_blur = &pb_opt,
        .theme_wave = &tw_opt,
        .layered_symbol = &lsym,
    };

    painter.paintEffects(&pt, rect, .{});
    var saw_glass = false;
    var saw_pb = false;
    var saw_wave = false;
    var path_count: usize = 0;
    for (painter.layers[0].items) |op| switch (op) {
        .push => |v| {
            if (v.group.glass != null) saw_glass = true;
            if (v.group.progressive_blur != null) saw_pb = true;
            if (v.group.theme_wave != null) saw_wave = true;
        },
        .item => |one| if (one.value == .path) {
            path_count += 1;
        },
        .pop => {},
    };
    if (comptime features.active.glass) {
        try std.testing.expect(saw_glass and saw_pb and saw_wave);
    }
    try std.testing.expectEqual(@as(usize, 2), path_count);

    painter.layers[0].clearRetainingCapacity();
    painter.setAccess(.{ .reduce_transparency = true, .dark = true });
    painter.glass(rect, &gl_opt, .{});
    if (comptime features.active.glass) {
        var saw_box = false;
        var saw_glass_rt = false;
        for (painter.layers[0].items) |op| switch (op) {
            .push => |v| if (v.group.glass != null) {
                saw_glass_rt = true;
            },
            .item => |one| if (one.value == .box) {
                saw_box = true;
                try std.testing.expectEqual(@as(f32, 1), one.value.box.fill.color[3]);
            },
            .pop => {},
        };
        try std.testing.expect(saw_box and !saw_glass_rt);
    }
}
