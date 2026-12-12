// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const kit = @import("zui_kit");

const Allocator = std.mem.Allocator;
const Node = kit.Node;
const Rect = kit.Rect;
const Color = kit.Color;
const Painter = kit.Painter;
const Text = kit.Text;
const tokens = kit.tokens;
const wet = kit.features.active.glass;

const Pose = enum {
    rest,
    travel,
    vertical,
    drag,
    flick,
    @"switch",
    slider,
    button,
    menu,
    select,
    dialog,
    toast,
    bar,
};
const Tone = enum { dark, light };
const usage =
    \\usage: liquid-demo [--state rest|travel|vertical|drag|flick|switch|slider
    \\                            |button|menu|select|dialog|toast|bar]
    \\                   [--look liquid|flat] [--tone dark|light] [--reduced]
    \\                   [--at <ms after the last step of travel, vertical, drag, flick>]
    \\                   [--trace]
    \\keys: l look, t tone, m reduced motion, p menu, d dialog, n toast, b bar, q quit
    \\
;
const scene_id = 1;
const bar_id = 2;
const started_ms: f64 = 1000;
const beat_ms = 40;
const content = [2]f32{ 860, 560 };
const Beat = struct {
    ms: f64,
    act: enum { none, choose, press, move, release } = .none,
    at: [2]f32 = .{ 0, 0 },
};
const travel_beats = [_]Beat{.{ .ms = 0, .act = .choose }};
const drag_beats = [_]Beat{
    .{ .ms = 0, .act = .press, .at = .{ 114, 81 } },
    .{ .ms = 160, .act = .move, .at = .{ 264, 81 } },
};
const flick_beats = [_]Beat{
    .{ .ms = 0, .act = .press, .at = .{ 272.5, 158 } },
    .{ .ms = 160, .act = .move, .at = .{ 276.5, 158 } },
    .{ .ms = 176, .act = .release, .at = .{ 282.5, 158 } },
    .{ .ms = 176 },
};
const across = [_][]const u8{ "Albums", "Artists", "Tracks", "Genres" };
const across_ids = [_][]const u8{ "across-0", "across-1", "across-2", "across-3" };
const down = [_][]const u8{ "Home", "Library", "Radio", "Settings" };
const down_ids = [_][]const u8{ "down-0", "down-1", "down-2", "down-3" };
const actions = [_][]const u8{ "Play", "Shuffle", "Queue" };
const tools = [_][2][]const u8{ .{ "more", "Menu" }, .{ "ask", "Dialog" }, .{ "note", "Toast" } };
const menu_rows = [_][]const u8{ "Add to queue", "Go to album", "Show details" };
const qualities = [_]kit.types.ChoiceOption{
    .{ .id = "small", .label = "Small files" },
    .{ .id = "high", .label = "High quality" },
    .{ .id = "best", .label = "Best quality" },
};
const Disc = struct { at: [2]f32, radius: f32, color: u32 };
const discs = [_]Disc{
    .{ .at = .{ 150, 110 }, .radius = 120, .color = 0x22d3eeff },
    .{ .at = .{ 430, 90 }, .radius = 90, .color = 0xa855f7ff },
    .{ .at = .{ 640, 290 }, .radius = 170, .color = 0xec4899ff },
    .{ .at = .{ 250, 420 }, .radius = 160, .color = 0x1d4ed8ff },
};
const lines = [_][]const u8{
    "Light bends at the rim of the glass",
    "The label below the lens stays readable",
    "Colour discs and text are the backdrop",
    "Each spring takes a new target at any time",
};

fn keep(arena: Allocator, value: anytype) Allocator.Error!*const @TypeOf(value) {
    const slot = try arena.create(@TypeOf(value));
    slot.* = value;
    return slot;
}

fn faint(color: Color, alpha: f32) Color {
    return .{ color[0], color[1], color[2], alpha };
}

const Page = struct {
    arena: Allocator,
    list: std.ArrayList(Node) = .empty,

    fn add(
        page: *Page,
        parent: u32,
        id: []const u8,
        widget: kit.Widget,
        label: []const u8,
        style: kit.Style,
    ) Allocator.Error!u32 {
        const at: u32 = @intCast(page.list.items.len);
        try page.list.append(page.arena, .{
            .id = id,
            .parent = parent,
            .widget = widget,
            .label = label,
            .style = try keep(page.arena, style),
        });
        var up = at;
        while (up != kit.types.none) : (up = page.list.items[up].parent) {
            page.list.items[up].end = at + 1;
        }
        return at;
    }

    fn segment(
        page: *Page,
        theme: *const kit.Theme,
        ids: []const []const u8,
        names: []const []const u8,
        chosen: usize,
        seat: Rect,
        row: bool,
    ) Allocator.Error!void {
        const count: f32 = @floatFromInt(names.len);
        const name: []const u8 = if (row) "across" else "down";
        const track = try page.add(0, name, .container, "", .{
            .position = .{ seat.x, seat.y },
            .width = 8 + seat.w * (if (row) count else 1),
            .height = 8 + seat.h * (if (row) 1 else count),
            .padding = .{ 4, 4 },
            .row = row,
            .radius = 4 + seat.h / 2,
            .background = faint(theme.text, 0.1),
        });
        const marker: []const u8 = if (row) "across-thumb" else "down-thumb";
        _ = try page.add(track, marker, .{ .surface = "" }, "", .{
            .radius = seat.h / 2,
            .background = faint(theme.text, 0.2),
            .paint = try keep(page.arena, kit.Paint{
                .thumb = true,
                .ease = tokens.motion.slide,
            }),
        });
        const plain = try keep(page.arena, kit.Paint{ .hide_lift = true });
        for (ids, names, 0..) |id, word, k| {
            const option = try page.add(track, id, .{ .surface = word }, "", .{
                .width = seat.w,
                .height = seat.h,
                .paint = plain,
            });
            page.list.items[option].active = k == chosen;
            _ = try page.add(option, word, .{ .text = word }, word, .{
                .width = seat.w,
                .height = seat.h,
                .foreground = if (k == chosen) theme.text else theme.text_secondary,
                .paint = try keep(page.arena, kit.Paint{
                    .text_align = .center,
                    .font_weight = 500,
                }),
            });
        }
    }
};

const Demo = struct {
    driver: kit.Driver = undefined,
    events: *kit.loop.Loop,
    pose: Pose = .rest,
    material: tokens.Material = .liquid,
    tone: Tone = .dark,
    reduced: bool = false,
    trace: bool = false,
    at_ms: f64 = 120,
    timer: kit.loop.Timer,
    beat: usize = 0,
    playing: bool = false,
    composed: bool = false,
    failed: bool = false,
    across_at: usize = 0,
    down_at: usize = 0,
    checked: bool = false,
    level: f64 = 0.6,
    posed: bool = false,
    menu: bool = false,
    toast: bool = false,
    bar: bool = false,
    asked: bool = false,
    closed_ns: u64 = 0,
    dialog: kit.overlays_extra.confirm.ConfirmDialog = .{},
    quality: []const u8 = qualities[1].id,

    fn parse(d: *Demo, args: []const [:0]const u8) bool {
        var at: usize = 0;
        while (at < args.len) : (at += 1) {
            const name = args[at];
            if (std.mem.eql(u8, name, "--reduced")) {
                d.reduced = true;
                continue;
            }
            if (std.mem.eql(u8, name, "--trace")) {
                d.trace = true;
                continue;
            }
            at += 1;
            if (at == args.len) return false;
            const value = args[at];
            if (std.mem.eql(u8, name, "--state")) {
                d.pose = std.meta.stringToEnum(Pose, value) orelse return false;
            } else if (std.mem.eql(u8, name, "--look")) {
                d.material = std.meta.stringToEnum(tokens.Material, value) orelse return false;
            } else if (std.mem.eql(u8, name, "--tone")) {
                d.tone = std.meta.stringToEnum(Tone, value) orelse return false;
            } else if (std.mem.eql(u8, name, "--at")) {
                d.at_ms = std.fmt.parseFloat(f64, value) catch return false;
            } else return false;
        }
        return true;
    }

    fn host(d: *Demo) kit.app.Host {
        return .{
            .context = d,
            .compose = compose,
            .style = style,
            .close = close,
            .ready = ready,
            .outcome = outcome,
            .edit = choose,
            .key = key,
            .first_drawn = begin,
        };
    }

    fn of(context: *anyopaque) *Demo {
        return @ptrCast(@alignCast(context));
    }

    fn themeOf(d: *const Demo) kit.Theme {
        var theme = if (d.tone == .dark) tokens.dark_theme else tokens.light_theme;
        if (d.material == .liquid) theme.popover[3] = 0.78;
        return theme;
    }

    fn style(context: *anyopaque) ?kit.app.Style {
        const d = of(context);
        const flat = if (d.tone == .dark) tokens.look.dark else tokens.look.light;
        const look = if (d.material == .liquid) tokens.look.liquid else flat;
        return .{ .theme = d.themeOf(), .look = look };
    }

    fn close(context: *anyopaque, reason: kit.app.CloseReason) void {
        const d = of(context);
        d.failed = reason == .failed;
        d.events.stop();
    }

    fn still(d: *Demo) void {
        _ = d.driver.applyDisplay(.{ .motion = .{ .reduced = d.reduced } });
    }

    fn ready(context: *anyopaque) void {
        of(context).still();
    }

    fn hold(d: *Demo, id: []const u8) void {
        const i = d.driver.interact;
        d.posed = true;
        i.down = true;
        i.assign(&i.press, scene_id, id);
        d.driver.requestFrame();
    }

    fn freeze(d: *Demo, on: bool) void {
        d.playing = on;
        if (comptime wet) {
            d.driver.painter.stage.frozen = on;
            d.driver.painter.stage.now = if (on) started_ms else 0;
        }
    }

    fn play(d: *Demo) void {
        if (!d.playing) return;
        if (!d.composed) return d.events.arm(d.timer, beat_ms);
        const beats: []const Beat = switch (d.pose) {
            .drag => &drag_beats,
            .flick => &flick_beats,
            else => &travel_beats,
        };
        const last = d.beat == beats.len;
        const end: Beat = .{ .ms = beats[beats.len - 1].ms + d.at_ms };
        const beat = if (last) end else beats[d.beat];
        if (comptime wet) d.driver.painter.stage.now = started_ms + beat.ms;
        const spot: kit.window.Pointer = .{ .x = beat.at[0], .y = beat.at[1], .button = 1 };
        const i = d.driver.interact;
        const arena = d.driver.event_arena.allocator();
        switch (beat.act) {
            .none => {},
            .choose => if (d.pose == .travel) {
                d.across_at = 2;
            } else {
                d.down_at = 2;
            },
            .press => i.event(arena, .{ .press = spot }),
            .move => i.event(arena, .{ .motion = spot }),
            .release => i.event(arena, .{ .release = spot }),
        }
        d.composed = false;
        d.beat += 1;
        d.driver.requestFrame();
        if (last) d.playing = false else d.events.arm(d.timer, beat_ms);
    }

    fn begin(context: *anyopaque) void {
        const d = of(context);
        switch (d.pose) {
            .rest => {},
            .travel, .vertical, .drag, .flick => {
                d.freeze(true);
                d.play();
            },
            .@"switch", .slider => d.hold(@tagName(d.pose)),
            .button => d.hold(actions[0]),
            .menu, .toast, .bar, .dialog => d.reveal(d.pose),
            .select => {
                const i = d.driver.interact;
                const at = i.find(scene_id, "quality") orelse return;
                const sc = i.scenes[at.s];
                const box = &sc.list[at.n];
                d.driver.openOptions(scene_id, sc.list, sc.boxes, box, &qualities, d.quality);
            },
        }
    }

    fn reveal(d: *Demo, pose: Pose) void {
        switch (pose) {
            .menu => d.menu = !d.menu,
            .toast => d.toast = !d.toast,
            .bar => d.bar = !d.bar,
            .dialog => {
                d.asked = true;
                d.dialog.open(.{
                    .title = "Remove this album?",
                    .body = "The files stay on the disk.",
                    .confirm_label = "Remove",
                    .tone = .destructive,
                });
            },
            else => return,
        }
        d.driver.requestFrame();
    }

    fn choose(context: *anyopaque, _: u32, _: []const u8, input: kit.types.Input) void {
        const wanted = input.text orelse return;
        for (qualities) |option| {
            if (std.mem.eql(u8, option.id, wanted)) of(context).quality = option.id;
        }
    }

    fn key(context: *anyopaque, _: Allocator, k: kit.window.Key) bool {
        const d = of(context);
        if (d.dialog.is_open) {
            _ = d.dialog.handleKey(k.sym, false);
            d.driver.requestFrame();
            return true;
        }
        if (k.text.len != 1) return false;
        switch (k.text[0]) {
            'l' => d.material = if (d.material == .liquid) .flat else .liquid,
            't' => d.tone = if (d.tone == .dark) .light else .dark,
            'm' => {
                d.reduced = !d.reduced;
                d.still();
            },
            'p' => d.reveal(.menu),
            'd' => d.reveal(.dialog),
            'n' => d.reveal(.toast),
            'b' => d.reveal(.bar),
            'q' => d.events.stop(),
            else => return false,
        }
        d.freeze(false);
        d.driver.requestFrame();
        return true;
    }

    fn outcome(context: *anyopaque, _: u32, node: *const Node, got: kit.interact.Outcome) void {
        const d = of(context);
        if (d.posed and d.driver.interact.clicked_ms == 0) return;
        d.posed = false;
        if (!d.playing) d.freeze(false);
        if (node.widget == .range and got.event == .edit) {
            d.level = std.fmt.parseFloat(f64, got.input.text orelse return) catch d.level;
        }
        if (got.event != .press) return;
        if (node.widget == .toggle) d.checked = !d.checked;
        if (node.widget == .popup or node.widget == .item) d.menu = false;
        for (tools, [_]Pose{ .menu, .dialog, .toast }) |tool, pose| {
            if (std.mem.eql(u8, node.id, tool[0])) d.reveal(pose);
        }
        if (std.mem.eql(u8, node.id, "toast-close")) d.toast = false;
        if (std.mem.eql(u8, node.id, "veil")) _ = d.dialog.handleBackdropPress();
        if (std.mem.eql(u8, node.id, "dialog-cancel")) _ = d.dialog.cancel();
        if (std.mem.eql(u8, node.id, "dialog-confirm")) _ = d.dialog.confirm();
        for (across_ids, down_ids, 0..) |a, b, at| {
            if (std.mem.eql(u8, node.id, a)) d.across_at = at;
            if (std.mem.eql(u8, node.id, b)) d.down_at = at;
        }
    }

    fn compose(
        context: *anyopaque,
        arena: Allocator,
        area: Rect,
        ns: u64,
        scenes: *std.ArrayList(kit.interact.Scene),
    ) Allocator.Error!void {
        const d = of(context);
        d.composed = true;
        try d.stack(arena, scenes, .{
            .scene = scene_id,
            .list = try d.nodes(arena, area, ns),
            .area = area,
            .now_ns = ns,
        }, .{});
        if (!d.bar) return;
        const room: Rect = .{ .x = 40, .y = 412, .w = @max(0, area.w - 80), .h = 64 };
        try d.stack(arena, scenes, .{
            .scene = bar_id,
            .list = try d.barNodes(arena, room),
            .area = room,
            .now_ns = ns,
        }, .{ .round = 22, .lifted = true });
    }

    fn stack(
        d: *Demo,
        arena: Allocator,
        scenes: *std.ArrayList(kit.interact.Scene),
        task: kit.layout.Arrange,
        shape: kit.interact.Shape,
    ) Allocator.Error!void {
        const boxes = d.driver.layout.arrange(arena, task);
        try scenes.append(arena, .{
            .id = task.scene,
            .list = task.list,
            .boxes = boxes,
            .frames = d.driver.layout.frames(task.scene),
            .shape = shape,
        });
    }

    fn barNodes(d: *Demo, arena: Allocator, room: Rect) Allocator.Error![]const Node {
        const theme = d.themeOf();
        var page: Page = .{ .arena = arena };
        const root = try page.add(kit.types.none, "bar", .container, "", .{
            .width = room.w,
            .height = room.h,
            .row = true,
            .center = true,
            .gap = 16,
            .background = faint(theme.background, 0.6),
            .paint = try keep(arena, kit.Paint{ .glass = &.{ .preset = .frost } }),
        });
        const words = [_][]const u8{ "Frost bar", "The backdrop is blurred" };
        for (words, [_]Color{ theme.text, theme.muted }) |word, ink| {
            _ = try page.add(root, word, .{ .text = word }, word, .{
                .width = 180,
                .height = 24,
                .foreground = ink,
            });
        }
        _ = try page.add(root, "bar-play", .{ .button = "Play" }, "Play", .{
            .width = 96,
            .height = 36,
            .radius = 18,
            .foreground = theme.text,
            .background = faint(theme.text, 0.12),
        });
        return page.list.items;
    }

    fn addTools(d: *Demo, page: *Page, theme: *const kit.Theme) Allocator.Error!void {
        var look: kit.Style = .{
            .width = 150,
            .height = 36,
            .radius = 18,
            .foreground = theme.text,
            .background = faint(theme.text, 0.12),
        };
        for (tools, 0..) |tool, k| {
            look.position = .{ 660, 60 + 46 * @as(f32, @floatFromInt(k)) };
            const at = try page.add(0, tool[0], .{ .button = tool[1] }, tool[1], look);
            if (k != 0) continue;
            const menu = try page.add(at, "more-menu", .{ .popup = .{ .open = d.menu } }, "", .{
                .width = 220,
                .height = 36,
                .inset = .{ 0, 0, null, null },
            });
            for (menu_rows) |row| _ = try page.add(menu, row, .{ .item = row }, row, .{
                .full_width = true,
                .height = 36,
                .padding = .{ 12, 0 },
                .radius = 8,
                .foreground = theme.text,
            });
        }
        look.position = .{ 660, 198 };
        look.padding = .{ 14, 0 };
        const chosen = for (qualities) |option| {
            if (std.mem.eql(u8, option.id, d.quality)) break option.label;
        } else "";
        _ = try page.add(0, "quality", .{ .choice = .{
            .options = &qualities,
            .selected = d.quality,
        } }, chosen, look);
    }

    fn addDialog(
        d: *Demo,
        page: *Page,
        theme: *const kit.Theme,
        area: Rect,
        ns: u64,
    ) Allocator.Error!void {
        const arena = page.arena;
        const table = d.driver.layout.table;
        const held = d.dialog.motion(table);
        const leaves = held.exit.?.opacity_duration_ms;
        if (d.dialog.is_open) d.closed_ns = 0 else if (d.closed_ns == 0) d.closed_ns = ns;
        const gone = d.reduced or ns -| d.closed_ns >= @as(u64, @intFromFloat(leaves * 1e6));
        if (!d.dialog.is_open and gone) {
            d.asked = false;
            d.closed_ns = 0;
            return;
        }
        const dim = tokens.pace(table, .fade_in);
        _ = try page.add(0, "veil", .{ .surface = "" }, "", .{
            .position = .{ 0, 0 },
            .width = area.w,
            .height = area.h,
            .background = .{ 0, 0, 0, 0.3 },
            .paint = try keep(arena, kit.Paint{ .z_index = 1000, .hide_lift = true }),
            .motion = try keep(arena, kit.types.Motion{
                .enter = .{ .transition = dim, .opacity_duration_ms = dim.cubic.duration_ms },
                .exit = .{
                    .transition = tokens.pace(table, .fade_out),
                    .opacity_duration_ms = leaves,
                },
                .exiting = held.exiting,
            }),
        });
        const box = try page.add(0, "dialog", .container, "", .{
            .position = .{
                (@min(area.w, content[0]) - 380) / 2,
                (@min(area.h, content[1]) - 176) / 2,
            },
            .width = 380,
            .height = 176,
            .padding = .{ 24, 22 },
            .gap = 12,
            .radius = 28,
            .border = 1,
            .background = theme.popover,
            .border_color = theme.border_strong,
            .paint = try keep(arena, kit.Paint{
                .z_index = 1001,
                .shadow = tokens.shadow.dark.float,
                .glass = &kit.overlays.surface,
            }),
            .motion = try keep(arena, held),
        });
        const spec = &d.dialog.spec;
        _ = try page.add(box, "dialog-title", .{ .text = spec.title }, spec.title, .{
            .full_width = true,
            .height = 28,
            .font_size = 18,
            .foreground = theme.text,
            .paint = try keep(arena, kit.Paint{ .font_weight = 600 }),
        });
        _ = try page.add(box, "dialog-body", .{ .text = spec.body }, spec.body, .{
            .full_width = true,
            .height = 36,
            .foreground = theme.text_secondary,
        });
        const row = try page.add(box, "dialog-row", .container, "", .{
            .full_width = true,
            .height = 40,
            .row = true,
            .gap = 12,
        });
        const ids = [_][]const u8{ "dialog-cancel", "dialog-confirm" };
        for (ids, [_][]const u8{ spec.cancel_label, spec.confirm_label }) |id, word| {
            _ = try page.add(row, id, .{ .button = word }, word, .{
                .width = 160,
                .height = 40,
                .radius = 20,
                .foreground = theme.text,
                .background = faint(theme.text, 0.12),
            });
        }
    }

    fn addToast(d: *Demo, page: *Page, theme: *const kit.Theme, area: Rect) Allocator.Error!void {
        const arena = page.arena;
        const held = kit.overlays.presence(.toast, d.driver.layout.table, false);
        const box = try page.add(0, "toast", .container, "", .{
            .position = .{ @min(area.w, content[0]) - 316, @min(area.h, content[1]) - 72 },
            .width = 300,
            .height = 56,
            .row = true,
            .center = true,
            .gap = 12,
            .radius = 22,
            .border = 1,
            .background = theme.popover,
            .border_color = theme.border_strong,
            .paint = try keep(arena, kit.Paint{
                .z_index = 1002,
                .shadow = tokens.shadow.dark.float,
                .glass = &kit.overlays.surface,
            }),
            .motion = try keep(arena, held),
        });
        const said = "Added to the queue";
        _ = try page.add(box, "toast-text", .{ .text = said }, said, .{
            .width = 170,
            .height = 24,
            .foreground = theme.text,
        });
        _ = try page.add(box, "toast-close", .{ .button = "Close" }, "Close", .{
            .width = 80,
            .height = 32,
            .radius = 16,
            .foreground = theme.text,
        });
    }

    fn nodes(d: *Demo, arena: Allocator, area: Rect, ns: u64) Allocator.Error![]const Node {
        const theme = d.themeOf();
        var page: Page = .{ .arena = arena };
        const whole: kit.Style = .{ .width = area.w, .height = area.h };
        _ = try page.add(kit.types.none, "root", .container, "", whole);
        _ = try page.add(0, "backdrop", .{ .custom = .{ .draw = drawBackdrop } }, "", .{
            .position = .{ 0, 0 },
            .width = area.w,
            .height = area.h,
        });
        const wide: Rect = .{ .x = 60, .y = 60, .w = 100, .h = 34 };
        try page.segment(&theme, &across_ids, &across, d.across_at, wide, true);
        const tall: Rect = .{ .x = 60, .y = 140, .w = 140, .h = 34 };
        try page.segment(&theme, &down_ids, &down, d.down_at, tall, false);
        _ = try page.add(0, "switch", .{ .toggle = .{ .checked = d.checked } }, "Switch", .{
            .position = .{ 260, 140 },
            .width = 160,
            .height = 36,
            .foreground = theme.text,
        });
        _ = try page.add(0, "slider", .{ .range = .{ .value = d.level } }, "", .{
            .position = .{ 260, 196 },
            .width = 320,
            .height = 36,
            .foreground = theme.accent,
            .paint = try keep(arena, kit.Paint{ .hide_label = true, .range = .{
                .track_height = 6,
                .thumb_size = 16,
                .active_thumb_size = 16,
                .background = faint(theme.text, 0.2),
                .thumb = theme.knob,
            } }),
        });
        for (actions, 0..) |name, k| {
            const left = 260 + 126 * @as(f32, @floatFromInt(k));
            _ = try page.add(0, name, .{ .button = name }, name, .{
                .position = .{ left, 252 },
                .width = 112,
                .height = 40,
                .radius = 20,
                .foreground = theme.text,
                .background = if (k == 2) @splat(0) else faint(theme.text, 0.12),
            });
        }
        _ = try page.add(0, "card", .{ .custom = .{ .draw = drawCard } }, "", .{
            .position = .{ 60, 340 },
            .width = 580,
            .height = 130,
            .radius = 20,
        });
        _ = try page.add(0, "status", .{ .custom = .{ .draw = drawStatus } }, "", .{
            .position = .{ 60, 500 },
            .width = 720,
            .height = 24,
        });
        try d.addTools(&page, &theme);
        if (d.asked) try d.addDialog(&page, &theme, area, ns);
        if (d.toast) try d.addToast(&page, &theme, area);
        return page.list.items;
    }
};

fn drawBackdrop(_: ?*const anyopaque, p: *Painter, texts: *Text, r: Rect, _: kit.types.State) void {
    const dark = p.theme.text[0] > 0.5;
    p.fill(r, @splat(0), tokens.rgba(if (dark) 0x0b1030ff else 0xe8ecffff));
    for (discs) |disc| p.fill(.{
        .x = r.x + disc.at[0] - disc.radius,
        .y = r.y + disc.at[1] - disc.radius,
        .w = 2 * disc.radius,
        .h = 2 * disc.radius,
    }, @splat(disc.radius), tokens.rgba(disc.color));
    const ink: kit.text.Style = .{ .size = 18, .weight = 600, .color = faint(p.theme.text, 0.6) };
    for (0..14) |k| {
        const y = r.y + 34 * @as(f32, @floatFromInt(k));
        const shown = lines[k % lines.len];
        texts.draw(shown, .{ .x = r.x + 24, .y = y, .w = 420, .h = 34 }, &ink);
        texts.draw(shown, .{ .x = r.x + 460, .y = y, .w = 420, .h = 34 }, &ink);
    }
}

fn drawCard(_: ?*const anyopaque, p: *Painter, texts: *Text, r: Rect, _: kit.types.State) void {
    if (wet and p.look.material == .liquid) {
        const tint = faint(p.theme.card, 0.83);
        p.glass(r, &.{ .preset = .sheet, .radius = 20, .tint = tint }, .{});
    } else p.fill(r, @splat(20), p.theme.card);
    const title: kit.text.Style = .{ .size = 17, .weight = 600, .color = p.theme.text };
    const body: kit.text.Style = .{ .color = p.theme.text_secondary };
    const left = r.x + 20;
    const width = r.w - 40;
    texts.draw("Sheet card", .{ .x = left, .y = r.y + 18, .w = width, .h = 26 }, &title);
    const about = "A sheet reads no backdrop. It has a fill, a rim line and a bevel light.";
    texts.draw(about, .{ .x = left, .y = r.y + 50, .w = width, .h = 22 }, &body);
    const keys = "Keys: l look, t tone, m motion, p menu, d dialog, n toast, b bar, q quit";
    texts.draw(keys, .{ .x = left, .y = r.y + 78, .w = width, .h = 22 }, &body);
}

fn drawStatus(_: ?*const anyopaque, p: *Painter, texts: *Text, r: Rect, _: kit.types.State) void {
    const meter = &kit.units.meter;
    const was = meter.enter(.trace);
    defer _ = meter.enter(was);
    var buffer: [200]u8 = undefined;
    const shown: []const u8 = if (p.trace) "CPU and GPU time: see the frame trace" else shown: {
        const phases = [_]kit.units.Phase{ .layout, .paint, .submit };
        var us: [phases.len]u64 = undefined;
        for (&us, phases) |*out, phase| out.* = meter.spent.get(phase) / 1000;
        var all: u64 = 0;
        for (std.enums.values(kit.units.Phase)) |phase| {
            if (phase != .event and phase != .trace) all += meter.spent.get(phase) / 1000;
        }
        meter.spent = .initFill(0);
        const format = "CPU {d} us (layout {d}, paint {d}, submit {d})   GPU {d} us";
        const values = .{ all, us[0], us[1], us[2], p.gpuTime() / 1000 };
        break :shown std.fmt.bufPrint(&buffer, format, values) catch return;
    };
    texts.draw(shown, r, &.{ .size = 13, .color = p.theme.text });
}

pub fn main(init: std.process.Init) !u8 {
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    const gpa = std.heap.c_allocator;
    var events: kit.loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    var demo: Demo = undefined;
    demo = .{ .events = &events, .timer = try events.addTimer(.init(&demo, Demo.play)) };
    if (!demo.parse(argv[@min(1, argv.len)..])) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    kit.units.meter.on = true;
    try demo.driver.open(gpa, .from(&events), .{
        .window = .{
            .title = "Liquid glass",
            .app_id = "zui-kit-liquid-demo",
            .width = 900,
            .height = 540,
        },
        .trace = demo.trace,
    }, demo.host());
    defer demo.driver.close();
    try events.run();
    return if (demo.failed) 1 else 0;
}
