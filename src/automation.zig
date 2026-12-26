// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("types.zig");
const units = @import("units.zig");
const window = @import("window/window.zig");
const layout = @import("layout/layout.zig");
const interact = @import("interact/interact.zig");
const Allocator = std.mem.Allocator;

const rolled: layout.Frame = .{ .tag = 0, .parent = types.none, .node = 0, .scroll = true };
const Op = enum { hover, wheel, key, activate, press, context, down, move, up, drag };

pub const Act = struct { kind: []const u8 = "", value: []const u8 = "" };
pub const Work = struct { kind: []const u8 = "", capability: []const u8 = "", action: Act = .{} };
pub const Control = struct {
    capability: []const u8,
    label: []const u8,
    kind: []const u8,
    actions: []const []const u8,
    surface: ?[]const u8 = null,
    options: []const []const u8 = &.{},
    minimum: ?f64 = null,
    maximum: ?f64 = null,
    value: ?f64 = null,
    enabled: bool = true,
    x: f64 = 0,
    y: f64 = 0,
    w: f64 = 0,
    h: f64 = 0,
};
pub const Hints = struct { clickable_text: bool = false, report_active: bool = false };
pub const HintFn = *const fn (*const types.Node) Hints;
pub const Refused = struct { code: []const u8, message: []const u8 };
pub const Result = union(enum) { catalog: []const Control, dispatched, refused: Refused };

pub fn kindOf(n: *const types.Node, hints: ?HintFn) []const u8 {
    return switch (n.widget) {
        .text_input, .text_area => "text",
        .range => "number",
        .choice, .menu => "option",
        .button, .item, .file_picker, .popup, .toggle, .surface => "button",
        .gesture => |g| if (g.pointer) "button" else "",
        .image => "image",
        .custom => "canvas",
        .text => blk: {
            if (hints) |f| if (f(n).clickable_text) break :blk "button";
            break :blk "caption";
        },
        .drag_region => |d| switch (d.target) {
            .local => "edge",
            .minimize, .maximize => "button",
            else => "",
        },
        else => if (n.style.scroll_x or n.style.scroll_y) "scroll" else "",
    };
}

pub fn labelOf(list: []const types.Node, at: usize) []const u8 {
    const end = @min(list.len, @max(at + 1, list[at].end));
    for (list[at..end]) |n| if (n.label.len != 0) return n.label;
    return "";
}

fn formatCap(arena: Allocator, scene_id: u32, id: []const u8) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{d}|{s}", .{ scene_id, id });
}

fn placed(off: [2]f32, r: units.Rect) units.Rect {
    return .{ .x = r.x - off[0], .y = r.y - off[1], .w = r.w, .h = r.h };
}

const Sight = struct {
    sc: interact.Scene,
    drifts: [][2]f32,
    open: []bool,

    fn of(
        ix: *const interact.Interact,
        arena: Allocator,
        sc: interact.Scene,
        now: u64,
    ) Allocator.Error!Sight {
        const s: Sight = .{
            .sc = sc,
            .drifts = try arena.alloc([2]f32, sc.frames.len),
            .open = try arena.alloc(bool, sc.list.len),
        };
        for (s.drifts, sc.frames) |*d, f| d.* = ix.layout.drift(sc.id, f, &sc.list[f.node], now);
        for (s.open, sc.list, sc.boxes) |*open, *node, *box| {
            open.* = node.widget == .popup or node.parent == types.none;
            if (open.*) continue;
            const up = &sc.list[node.parent];
            const held = if (up.widget == .window_list) ix.layout.find(sc.id, up.id) else null;
            const built = if (held) |e| e.under != 0 else false;
            open.* = if (built) s.meets(box) else s.open[node.parent];
        }
        return s;
    }

    fn rest(s: Sight, frame: u32, p: [2]f32) [2]f32 {
        var q = p;
        var at = frame;
        while (at != types.none) : (at = s.sc.frames[at].parent) {
            q = .{ q[0] - s.drifts[at][0], q[1] - s.drifts[at][1] };
        }
        return q;
    }

    fn meets(s: Sight, box: *const interact.Box) bool {
        const rect = placed(s.rest(box.frame, .{ 0, 0 }), box.rect);
        var at = box.frame;
        while (at != types.none) : (at = s.sc.frames[at].parent) {
            const edge = s.sc.frames[at].clip orelse continue;
            const off = s.rest(s.sc.frames[at].parent, .{ 0, 0 });
            if (!rect.meets(placed(off, edge))) return false;
        }
        return true;
    }

    fn framed(s: Sight, frame: u32, p: [2]f32) bool {
        var at = frame;
        while (at != types.none) : (at = s.sc.frames[at].parent) {
            const edge = s.sc.frames[at].clip orelse continue;
            if (!interact.inside(edge, s.rest(s.sc.frames[at].parent, p))) return false;
        }
        return true;
    }
};

fn catalog(
    ix: *const interact.Interact,
    arena: Allocator,
    hints: ?HintFn,
) Allocator.Error![]const Control {
    var list: std.ArrayList(Control) = .empty;
    const now = units.clock(.MONOTONIC);
    for (ix.scenes) |sc| {
        const sight: Sight = try .of(ix, arena, sc, now);
        for (sc.list, sc.boxes, sight.open, 0..) |*n, *b, open, at| {
            if (!b.shown or !open or (b.ahead and b.frame == types.none)) continue;
            const kind = kindOf(n, hints);
            if (kind.len == 0) continue;
            const spot = placed(sight.rest(b.frame, .{ 0, 0 }), b.rect);
            const middle: [2]f32 = .{ spot.x + spot.w / 2, spot.y + spot.h / 2 };
            if (b.ahead and !sight.framed(b.frame, middle)) continue;
            const range = if (n.widget == .range) n.widget.range else null;
            const actions: []const []const u8 = switch (kind[0]) {
                'n', 't', 'o' => &.{ "press", "edit" },
                's', 'e' => &.{ "wheel", "drag", "down", "move", "up" },
                else => &.{ "press", "activate" },
            };
            const axis: usize = @intFromBool(n.style.scroll_y);
            const span = b.content[axis] - (if (axis == 1) b.rect.h else b.rect.w);
            const slid = if (kind[0] == 's')
                ix.layout.drift(sc.id, rolled, n, now)
            else
                b.scroll;
            const share = if (span > 1) (b.scroll[axis] - slid[axis]) / span else 0;
            const active: ?f64 = if (hints) |f|
                (if (f(n).report_active) (if (n.active) @as(f64, 1) else 0) else null)
            else
                null;
            try list.append(arena, .{
                .capability = try formatCap(arena, sc.id, n.id),
                .label = switch (kind[0]) {
                    'c', 'i' => "",
                    's' => n.label,
                    else => labelOf(sc.list, at),
                },
                .x = spot.x,
                .y = spot.y,
                .w = spot.w,
                .h = spot.h,
                .kind = kind,
                .enabled = n.enabled,
                .actions = actions,
                .minimum = if (range) |r| r.min else null,
                .maximum = if (range) |r| r.max else null,
                .value = if (range) |r| r.value else if (kind[0] == 's') share else active,
            });
        }
    }
    return list.items;
}

pub fn execute(
    ix: *interact.Interact,
    arena: Allocator,
    work: Work,
    hints: ?HintFn,
) Allocator.Error!Result {
    if (std.mem.eql(u8, work.kind, "catalog")) {
        return .{ .catalog = try catalog(ix, arena, hints) };
    }
    const id = work.capability;
    const parts = std.mem.cutScalar(u8, id, '|') orelse {
        return .{ .refused = .{ .code = "not_found", .message = id } };
    };
    const scene = std.fmt.parseInt(u32, parts[0], 10) catch {
        return .{ .refused = .{ .code = "not_found", .message = id } };
    };
    const hit = ix.find(scene, parts[1]) orelse {
        return .{ .refused = .{ .code = "not_found", .message = id } };
    };
    const node = &ix.scenes[hit.s].list[hit.n];
    const box = ix.scenes[hit.s].boxes[hit.n];
    if (!box.shown) return .{ .refused = .{ .code = "not_found", .message = id } };
    const act = work.action.kind;
    if (std.mem.eql(u8, act, "edit")) {
        if (std.mem.eql(u8, kindOf(node, hints), "button")) {
            return .{ .refused = .{ .code = "unsupported", .message = act } };
        }
        ix.send(arena, hit.s, hit.n, .edit, .{ .text = work.action.value });
        return .dispatched;
    }
    const op = std.meta.stringToEnum(Op, act) orelse {
        return .{ .refused = .{ .code = "unsupported", .message = act } };
    };
    const amount = std.fmt.parseFloat(f32, work.action.value) catch 0;
    const now = units.clock(.MONOTONIC);
    const r = placed(ix.rest(ix.scenes[hit.s], box.frame, .{ 0, 0 }, now), box.rect);
    const button: u32 = if (op == .context) 3 else 1;
    const p: window.Pointer = .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2, .button = button };
    const sym: u32 = @intFromFloat(@max(0, amount));
    const key = std.mem.zeroInit(window.Key, .{ .sym = sym, .down = true });
    const up = std.mem.zeroInit(window.Key, .{ .sym = sym, .down = false });
    const turn = .{
        .x = p.x,
        .y = p.y,
        .dy = amount * 15,
        .lines = .{ 0, amount },
        .wheel = true,
    };
    const click = [_]window.Event{ .{ .motion = p }, .{ .press = p }, .{ .release = p } };
    const region = node.widget == .drag_region;
    const grip = @min(r.x + r.w, box.clip.x + box.clip.w) - 3;
    const edge: window.Pointer = .{ .x = grip, .y = if (region) p.y else r.y + 1, .button = 1 };
    var moved = edge;
    const held = op == .move or op == .up;
    if (region) {
        moved.x += amount;
    } else {
        moved.y = if (held) r.y + amount * r.h else moved.y + amount;
    }
    const grab = [_]window.Event{ .{ .motion = edge }, .{ .press = edge } };
    const steps: []const window.Event = switch (op) {
        .hover => click[0..1],
        .wheel => &.{.{ .scroll = std.mem.zeroInit(window.Scroll, turn) }},
        .key => &.{ .{ .key = key }, .{ .key = up } },
        .activate => &(click ++ click),
        .press, .context => &click,
        .down => &grab,
        .move => &.{.{ .motion = moved }},
        .up => &.{.{ .release = moved }},
        .drag => &(grab ++ [_]window.Event{ .{ .motion = moved }, .{ .release = moved } }),
    };
    for (steps) |e| ix.event(arena, e);
    return .dispatched;
}

const same = std.testing.expectEqualStrings;
const fixtures = @import("fixtures.zig");
const listing = @import("layout/list.zig");

fn testHints(n: *const types.Node) Hints {
    return .{
        .clickable_text = n.user_data == 1,
        .report_active = n.user_data == 2,
    };
}

fn controlList(list: []const types.Node, boxes: []const interact.Box) [1]interact.Scene {
    return .{.{ .id = 1, .handler = null, .list = list, .boxes = boxes }};
}

test "a control kind follows the widget and a scrolling container is a scroll" {
    const Widget = types.Widget;
    const Case = struct { widget: Widget, kind: []const u8 };
    const bare = "";
    const pointer: Widget = .{ .gesture = .{ .pointer = true, .wheel = false, .keyboard = false } };
    const wheel: Widget = .{ .gesture = .{ .pointer = false, .wheel = true, .keyboard = false } };
    const image: Widget = .{ .image = .{ .url = "", .alt = bare, .flip_y = false, .opacity = 1 } };
    const edge: Widget = .{ .drag_region = .{ .label = bare, .target = .local } };
    const min_w: Widget = .{ .drag_region = .{ .label = bare, .target = .minimize } };
    const max_w: Widget = .{ .drag_region = .{ .label = bare, .target = .maximize } };
    const win_w: Widget = .{ .drag_region = .{ .label = bare, .target = .window } };
    const cases = [_]Case{
        .{ .widget = .{ .button = bare }, .kind = "button" },
        .{ .widget = .{ .toggle = .{ .label = bare, .checked = false } }, .kind = "button" },
        .{ .widget = fixtures.slider(), .kind = "number" },
        .{ .widget = .{ .text_area = .{ .label = bare, .value = "", .rows = 1 } }, .kind = "text" },
        .{ .widget = pointer, .kind = "button" },
        .{ .widget = wheel, .kind = "" },
        .{ .widget = .{ .text = "t" }, .kind = "caption" },
        .{ .widget = image, .kind = "image" },
        .{ .widget = edge, .kind = "edge" },
        .{ .widget = min_w, .kind = "button" },
        .{ .widget = max_w, .kind = "button" },
        .{ .widget = win_w, .kind = "" },
        .{ .widget = .container, .kind = "" },
    };
    for (cases) |case| {
        const control = fixtures.node("a", case.widget, &fixtures.plain);
        try same(case.kind, kindOf(&control, null));
    }
    const scrolling: types.Style = .{ .scroll_y = true };
    try same("scroll", kindOf(&fixtures.node("a", .container, &scrolling), null));
    var link = fixtures.node("l", .{ .text = "t" }, &fixtures.plain);
    link.user_data = 1;
    try same("button", kindOf(&link, testHints));
}

test "the label of a control is the first label in its subtree" {
    var list = [_]types.Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("icon", .container, &fixtures.plain),
        fixtures.node("name", .{ .text = "Hello" }, &fixtures.plain),
    };
    list[0].end = 3;
    list[1].end = 2;
    list[2].end = 3;
    list[2].label = "Hello";
    try same("Hello", labelOf(&list, 0));
    try same("", labelOf(&list, 1));
    try same("Hello", labelOf(&list, 2));
}

test "the control catalog lists the shown and enabled controls of the scenes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var list = [_]types.Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.button("go"),
        fixtures.button("off"),
        fixtures.button("away"),
        fixtures.button("below"),
    };
    list[0].end = 5;
    list[1].label = "Go";
    list[2].enabled = false;
    var boxes: [5]interact.Box = undefined;
    for (&boxes) |*one| one.* = fixtures.box(0, 0, 9, 9, 0);
    boxes[3].shown = false;
    boxes[4].ahead = true;
    var scenes: [2]interact.Scene = @splat(controlList(&list, &boxes)[0]);
    scenes[1].id = 12;
    var ix: interact.Interact = undefined;
    ix.scenes = &scenes;
    const res = try execute(&ix, arena.allocator(), .{ .kind = "catalog" }, null);
    try std.testing.expectEqual(@as(usize, 4), res.catalog.len);
    try same("1|go", res.catalog[0].capability);
    try same("Go", res.catalog[0].label);
    try same("button", res.catalog[0].kind);
    try same("1|off", res.catalog[1].capability);
    try std.testing.expect(!res.catalog[1].enabled);
    try same("12|go", res.catalog[2].capability);
    try same("12|off", res.catalog[3].capability);
    const drawn = fixtures.node("drawn", .{ .custom = undefined }, &fixtures.plain);
    try same("canvas", kindOf(&drawn, null));
}

test "the catalog leaves out only a row past the edge that a list builds ahead of its scroller" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var list = [_]types.Node{
        fixtures.node("pane", .container, &fixtures.plain),
        fixtures.node("rows", .{ .window_list = listing.flat(9, 0) }, &fixtures.plain),
        fixtures.button("near"),
        fixtures.button("past"),
        fixtures.button("below"),
    };
    var boxes: [5]interact.Box = undefined;
    boxes[0] = fixtures.box(0, 0, 100, 50, 0);
    for (list[1..], boxes[1..], [_]u32{ 0, 1, 1, 0 }, [_]f32{ 0, 40, 60, 80 }) |*n, *b, up, y| {
        n.parent, b.* = .{ up, fixtures.box(0, y, 9, 9, 0) };
        b.frame = 0;
    }
    const frames = [_]layout.Frame{.{
        .tag = 1,
        .parent = types.none,
        .node = 0,
        .clip = .{ .w = 100, .h = 50 },
        .scroll = true,
    }};
    const scenes = [_]interact.Scene{
        .{ .id = 1, .list = &list, .boxes = &boxes, .frames = &frames },
    };
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    try l.scenes.put(l.gpa, 1, .{});
    var ix: interact.Interact = undefined;
    ix.scenes, ix.layout = .{ &scenes, l };
    const all = [_][]const u8{ "1|near", "1|past", "1|below" };
    for ([_]u64{ 1, 0 }, [_][]const []const u8{ &.{ all[0], all[2] }, &all }) |under, want| {
        try l.scenes.getPtr(1).?.map.put(l.gpa, layout.hash(0, "rows"), .{ .under = under });
        const res = try execute(&ix, arena.allocator(), .{ .kind = "catalog" }, null);
        try std.testing.expectEqual(want.len, res.catalog.len);
        for (want, res.catalog) |id, control| try same(id, control.capability);
    }
}

test "a control with an active hint carries its active state as the value" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var list = [_]types.Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.button("chosen"),
        fixtures.button("other"),
        fixtures.button("plain"),
        fixtures.node("seek", fixtures.slider(), &fixtures.plain),
    };
    list[0].end = 5;
    for ([_]usize{ 1, 2, 4 }) |at| list[at].user_data = 2;
    list[1].active = true;
    list[4].active = true;
    var boxes: [5]interact.Box = undefined;
    for (&boxes) |*one| one.* = fixtures.box(0, 0, 9, 9, 0);
    const scenes = controlList(&list, &boxes);
    var ix: interact.Interact = undefined;
    ix.scenes = &scenes;
    const res = try execute(&ix, arena.allocator(), .{ .kind = "catalog" }, testHints);
    try std.testing.expectEqual(@as(usize, 4), res.catalog.len);
    try std.testing.expectEqual(@as(?f64, 1), res.catalog[0].value);
    try std.testing.expectEqual(@as(?f64, 0), res.catalog[1].value);
    try std.testing.expectEqual(@as(?f64, null), res.catalog[2].value);
    try std.testing.expectEqual(@as(?f64, 0), res.catalog[3].value);
}

test "a work item is refused when the control is missing or the action is unknown" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const list = [_]types.Node{ fixtures.button("go"), fixtures.button("away") };
    var boxes = [_]interact.Box{ fixtures.box(0, 0, 9, 9, 0), fixtures.box(0, 0, 9, 9, 0) };
    boxes[1].shown = false;
    const scenes = controlList(&list, &boxes);
    var ix: interact.Interact = undefined;
    ix.scenes = &scenes;
    for ([_][]const u8{ "none", "x|go", "1|nope", "1|away" }) |capability| {
        const work: Work = .{ .capability = capability };
        const res = try execute(&ix, arena.allocator(), work, null);
        try same("not_found", res.refused.code);
    }
    for ([_][]const u8{ "edit", "nope" }) |kind| {
        const work: Work = .{ .capability = "1|go", .action = .{ .kind = kind } };
        const res = try execute(&ix, arena.allocator(), work, null);
        try same("unsupported", res.refused.code);
    }
}

test "a wheel action scrolls at the control and leaves the hover with the real pointer" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const scrolling: types.Style = .{ .scroll_y = true };
    var list = [_]types.Node{
        fixtures.node("side-list", .container, &scrolling),
        fixtures.button("side-item@a"),
        fixtures.button("side-item@b"),
    };
    for (&list, [_]u32{ 3, 2, 3 }, [_]u32{ types.none, 0, 0 }) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    const boxes = [_]interact.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 10, 100, 40, 0),
        fixtures.box(0, 50, 100, 40, 0),
    };
    const scenes = controlList(&list, &boxes);
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    var ix = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .scenes = &scenes,
    });
    defer ix.assign(&ix.hover, 0, null);
    ix.event(arena.allocator(), .{ .motion = .{ .x = 50, .y = 20 } });
    try same("side-item@a", l.hover.id);
    const up: Act = .{ .kind = "wheel", .value = "-3" };
    const work: Work = .{ .capability = "1|side-list", .action = up };
    const res = try execute(&ix, arena.allocator(), work, null);
    try std.testing.expect(res == .dispatched);
    try same("side-item@a", ix.hover.?.id);
    try same("side-item@a", l.hover.id);
}

test "the catalog reports the share of a list that slid on the GPU without a new layout" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const scrolling: types.Style = .{ .scroll_y = true };
    var list = [_]types.Node{fixtures.node("side-list", .container, &scrolling)};
    list[0].end = 1;
    var boxes = [_]interact.Box{fixtures.box(0, 0, 100, 100, 0)};
    boxes[0].content = .{ 100, 300 };
    boxes[0].scroll = .{ 0, 100 };
    const scenes = controlList(&list, &boxes);
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    try l.scenes.put(l.gpa, 1, .{});
    try l.scenes.getPtr(1).?.map.put(l.gpa, std.hash.Wyhash.hash(0, "side-list"), .{
        .scroll = .{ 0, 100 },
        .base = .{ 0, 100 },
        .view = .{ 100, 100 },
        .limit = .{ 0, 200 },
        .reach = .{ .{ 0, 100 }, .{ 0, 300 } },
        .tags = .{ 7, 8 },
    });
    try std.testing.expect(l.scrollBy(1, "side-list", .{ 0, -100 }, null, 0));
    try std.testing.expect(!l.stale);
    var ix: interact.Interact = undefined;
    ix.scenes = &scenes;
    ix.layout = l;
    const res = try execute(&ix, arena.allocator(), .{ .kind = "catalog" }, null);
    try std.testing.expectEqual(@as(?f64, 0), res.catalog[0].value);
}

test "the catalog lists a row built ahead when a scroll without a new layout shows it" {
    const frame: types.Style = .{ .width = 100, .height = 100, .scroll_y = true };
    const row: types.Style = .{ .width = 100, .height = 40 };
    const ids = [_][]const u8{ "r0", "r1", "r2", "r3", "r4" };
    var list: [ids.len + 1]types.Node = undefined;
    list[0] = fixtures.node("list", .container, &frame);
    list[0].end = list.len;
    for (ids, 1..) |id, at| {
        list[at] = fixtures.node(id, .{ .button = "" }, &row);
        list[at].parent, list[at].end = .{ 0, @intCast(at + 1) };
    }
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
        l.motions.deinit(l.gpa);
    }
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const area: units.Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    const task: layout.Arrange = .{ .scene = 1, .list = &list, .area = area, .now_ns = 0 };
    _ = l.arrange(a, task);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 90 }, null, 0));
    _ = l.arrange(a, task);
    try std.testing.expect(l.widen(true));
    var scenes = controlList(&list, l.arrange(a, task));
    scenes[0].frames = l.frames(1);
    l.stale = false;
    try std.testing.expect(scenes[0].boxes[1].ahead and scenes[0].boxes[2].ahead);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, -40 }, null, 0));
    try std.testing.expect(!l.stale);
    var ix = fixtures.interact(std.testing.allocator, .{ .layout = &l, .scenes = &scenes });
    const res = try execute(&ix, a, .{ .kind = "catalog" }, null);
    var seen: [2]bool = @splat(false);
    for (res.catalog) |c| for (&seen, [_][]const u8{ "1|r0", "1|r1" }) |*s, id| {
        s.* = s.* or std.mem.eql(u8, c.capability, id);
    };
    try std.testing.expectEqual([2]bool{ false, true }, seen);
}
