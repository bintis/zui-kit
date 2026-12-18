// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const window = @import("window/window.zig");
const uikit = @import("window/uikit.zig");
const paint = @import("paint/paint.zig");
const text = @import("text/text.zig");

const ground: paint.Color = .{ 0, 0.3, 0.9, 1 };
const title = "zui-kit on iOS · UIKit · Metal";

const Smoke = struct {
    gpa: std.mem.Allocator,
    events: loop.Loop = undefined,
    win: *window.Window = undefined,
    painter: *paint.Painter = undefined,
    texts: *text.Text = undefined,
    frames: u32 = 0,

    fn event(context: *anyopaque, value: window.Event) void {
        const s: *Smoke = @ptrCast(@alignCast(context));
        switch (value) {
            .frame => {
                s.frames += 1;
                s.draw();
                if (s.frames == 60) std.debug.print("frames={d}\n", .{s.frames});
            },
            .resize => |size| {
                s.painter.resize(size);
                s.win.requestFrame(0);
            },
            .touch => |t| std.debug.print("touch id={d} phase={t} x={d} y={d}\n", .{
                t.id,
                t.phase,
                t.x,
                t.y,
            }),
            .insets => |edges| std.debug.print("insets={any}\n", .{edges}),
            .keyboard => |area| std.debug.print("keyboard={any}\n", .{area}),
            .lifecycle => |phase| std.debug.print("lifecycle={t}\n", .{phase}),
            .text => |typed| std.debug.print("text={s}\n", .{typed}),
            .preedit => |pre| std.debug.print("preedit={s}\n", .{pre.text}),
            .delete_text => |around| std.debug.print("delete={any}\n", .{around}),
            .key => |k| std.debug.print("key sym={x} down={any}\n", .{ k.sym, k.down }),
            else => {},
        }
    }

    fn draw(s: *Smoke) void {
        const p = s.painter;
        const size = s.win.size();
        if (!p.begin(&.{})) return;
        const w: f32 = @floatFromInt(size.width);
        const h: f32 = @floatFromInt(size.height);
        p.fill(.{ .w = w, .h = h }, @splat(0), ground);
        s.texts.draw(title, .{ .x = 24, .y = 80, .w = w - 48, .h = 40 }, &.{ .size = 22 });
        _ = p.present(&.{});
    }
};

fn run(s: *Smoke) u8 {
    s.events = loop.Loop.init(s.gpa, .{}) catch return 2;
    defer s.events.deinit();
    const options: window.Options = .{
        .title = "zui-kit iOS check",
        .app_id = "org.zui.KitCheck",
        .width = 390,
        .height = 844,
    };
    const sink: window.Sink = .{ .context = s, .event = Smoke.event };
    s.win = window.Window.open(s.gpa, loop.EventLoop.from(&s.events), options, sink) catch
        return 3;
    defer s.win.close();
    s.painter = paint.Painter.open(s.gpa, false, s.win) catch return 5;
    defer s.painter.close();
    s.texts = text.Text.open(s.gpa, s.painter) catch return 8;
    defer s.texts.close();
    s.win.setTextInput(.{
        .text = "",
        .cursor = 0,
        .anchor = 0,
        .caret = .{ .x = 24, .y = 140, .w = 2, .h = 24 },
    });
    s.events.run() catch return 4;
    return 0;
}

pub fn main(init: std.process.Init) u8 {
    var s: Smoke = .{ .gpa = init.gpa };
    uikit.launch(&s, run);
}
