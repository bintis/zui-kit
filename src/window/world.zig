// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const builtin = @import("builtin");
const w = @import("window.zig");

pub const on = @import("../features.zig").active.world;

pub const part = if (!on)
    absent
else if (builtin.abi.isAndroid())
    plain
else switch (builtin.os.tag) {
    .windows => @import("world_windows.zig"),
    .macos, .ios => plain,
    else => @import("world_linux.zig"),
};

const plain = struct {
    pub const Cursor = void;

    pub fn makeCursor(_: *w.Window, _: *const w.CursorImage) ?Cursor {
        return null;
    }

    pub fn setCursorImage(_: *w.Window, _: Cursor) void {}

    pub fn freeCursor(_: *w.Window, _: Cursor) void {}

    pub fn confine(_: *w.Window, _: bool) void {}
};

const absent = struct {
    pub const Cursor = void;
    pub const Kept = struct {};

    pub fn makeCursor(_: anytype, _: anytype) noreturn {
        @compileError(missing("Window.makeCursor"));
    }

    pub fn setCursorImage(_: anytype, _: anytype) noreturn {
        @compileError(missing("Window.setCursorImage"));
    }

    pub fn freeCursor(_: anytype, _: anytype) noreturn {
        @compileError(missing("Window.freeCursor"));
    }

    pub fn confine(_: anytype, _: anytype) noreturn {
        @compileError(missing("Window.confine"));
    }
};

pub fn missing(comptime name: []const u8) []const u8 {
    return "window." ++ name ++ " needs the build option world of zui-kit, which is off: " ++
        "set .world = true for the zui_kit dependency or give -Dworld=true";
}
