// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const zui = @import("zui");
const world = @import("kit_options").world;
pub const zui_features: zui.Features = .{ .world = world, .direct = true };

pub fn main() !void {
    for (@import("builtin").test_functions) |entry| try entry.func();
}
