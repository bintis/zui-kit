// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const window = @import("window/window.zig");
const paint = @import("paint/paint.zig");
const text = @import("text/text.zig");

extern fn __android_log_write(priority: c_int, tag: [*:0]const u8, message: [*:0]const u8) c_int;

const info = 4;
const ground: paint.Color = .{ 0, 0.3, 0.9, 1 };
const lines = [_][]const u8{
    "zui-kit on Android · Vulkan · FreeType",
    "中文 日本語 한국어 - CJK fallback",
};
const areas = [_]paint.Rect{
    .{ .x = 24, .y = 60, .w = 320, .h = 40 },
    .{ .x = 24, .y = 130, .w = 320, .h = 30 },
};
const sizes = [_]f32{ 20, 16 };

const Smoke = struct {
    events: loop.Loop = undefined,
    win: *window.Window = undefined,
    frames: u32 = 0,
    resizes: u32 = 0,
    touches: u32 = 0,
    painter: *paint.Painter = undefined,
    texts: *text.Text = undefined,
    blue: bool = false,

    fn event(context: *anyopaque, value: window.Event) void {
        const s: *Smoke = @ptrCast(@alignCast(context));
        switch (value) {
            .frame => {
                s.frames += 1;
                s.draw();
                if (s.frames == 120) s.events.stop() else s.win.requestFrame(16);
            },
            .resize => |size| {
                s.resizes += 1;
                s.painter.resize(size);
                s.win.requestFrame(0);
            },
            .touch => |touch| {
                s.touches += 1;
                if (touch.phase != .up) return;
                say("touch id={d} x={d} y={d}", .{ touch.id, touch.x, touch.y });
            },
            .close => s.events.stop(),
            else => {},
        }
    }

    fn draw(s: *Smoke) void {
        const p = s.painter;
        if (p.canvas.tapped() catch null) |tap| {
            if (tap.pixels.len >= 4) s.blue = tap.pixels[0] > 150 and tap.pixels[2] < 100;
        }
        if (!p.begin(&.{})) return;
        const size = s.win.size();
        const full: paint.Rect = .{
            .w = @floatFromInt(size.width),
            .h = @floatFromInt(size.height),
        };
        p.fill(full, @splat(0), ground);
        for (lines, areas, sizes) |line, area, height| {
            s.texts.draw(line, area, &.{ .size = height, .weight = 700 });
        }
        _ = p.present(&.{});
    }
};

fn say(comptime format: []const u8, args: anytype) void {
    var buffer: [512]u8 = undefined;
    const message = std.fmt.bufPrintSentinel(&buffer, format, args, 0) catch return;
    _ = __android_log_write(info, "ZuiKitCheck", message.ptr);
}

comptime {
    _ = &main;
}

pub fn main(init: std.process.Init) u8 {
    var s: Smoke = .{};
    s.events = loop.Loop.init(init.gpa, .{}) catch return 2;
    defer s.events.deinit();
    const options: window.Options = .{
        .title = "zui-kit Android check",
        .app_id = "org.zui.KitCheck",
        .width = 360,
        .height = 640,
    };
    const sink: window.Sink = .{ .context = &s, .event = Smoke.event };
    s.win = window.Window.open(init.gpa, loop.EventLoop.from(&s.events), options, sink) catch {
        say("window open failed", .{});
        return 3;
    };
    defer s.win.close();
    const size = s.win.size();
    s.painter = paint.Painter.open(init.gpa, false, s.win) catch {
        say("painter open failed", .{});
        return 5;
    };
    defer s.painter.close();
    s.texts = text.Text.open(init.gpa, s.painter) catch {
        say("text open failed", .{});
        return 8;
    };
    defer s.texts.close();
    _ = s.painter.canvas.tapped() catch return 6;
    s.win.requestFrame(0);
    s.events.run() catch return 4;
    const format = "frames={d} resizes={d} touches={d} size={d}x{d} scale={d} blue={any}";
    say(format, .{ s.frames, s.resizes, s.touches, size.width, size.height, size.scale, s.blue });
    return if (s.frames > 0 and s.blue) 0 else 1;
}
