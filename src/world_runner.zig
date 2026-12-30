// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const zui = @import("zui");
pub const zui_features: zui.Features = .{ .world = true, .direct = true };

pub fn main() !void {
    for (@import("builtin").test_functions) |entry| try entry.func();
}
