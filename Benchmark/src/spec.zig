// Copyright (c) 2026 Bintis@Xiryn and gui-bench contributors
// SPDX-License-Identifier: MIT AND Apache-2.0
const std = @import("std");
const kit = @import("zui_kit");
const zui = kit.zui;

pub const DEFAULT_ROWS: usize = 100;
pub const USAGE: []const u8 = "[--scenario app|list] [--rows N]";

pub const Scenario = union(enum) {
    app: usize,
    list: usize,

    pub fn title(self: Scenario) [:0]const u8 {
        return switch (self) {
            .app => "gui-bench app",
            .list => "gui-bench list",
        };
    }

    pub fn count(self: Scenario) usize {
        return switch (self) {
            .app => |n| n,
            .list => |n| n,
        };
    }
};

pub const CliError = error{
    MissingValue,
    BadNumber,
    UnknownScenario,
    UnknownArgument,
};

pub fn parseCli(args: []const []const u8) CliError!Scenario {
    var scenario: []const u8 = "app";
    var rows: usize = DEFAULT_ROWS;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        var opt: []const u8 = arg;
        var inline_val: ?[]const u8 = null;
        if (std.mem.indexOfScalar(u8, arg, '=')) |eq| {
            opt = arg[0..eq];
            inline_val = arg[eq + 1 ..];
        }
        if (std.mem.eql(u8, opt, "--scenario")) {
            scenario = inline_val orelse blk: {
                if (i + 1 >= args.len) return error.MissingValue;
                i += 1;
                break :blk args[i];
            };
        } else if (std.mem.eql(u8, opt, "--rows")) {
            const val = inline_val orelse blk: {
                if (i + 1 >= args.len) return error.MissingValue;
                i += 1;
                break :blk args[i];
            };
            rows = std.fmt.parseInt(usize, val, 10) catch return error.BadNumber;
        } else {
            return error.UnknownArgument;
        }
    }
    if (std.mem.eql(u8, scenario, "app")) return .{ .app = rows };
    if (std.mem.eql(u8, scenario, "list")) return .{ .list = rows };
    return error.UnknownScenario;
}

pub const WINDOW_W: f32 = 1280.0;
pub const WINDOW_H: f32 = 800.0;

pub const SIDEBAR_WIDTH: f32 = 240.0;
pub const TOPBAR_HEIGHT: f32 = 64.0;
pub const CONTENT_PADDING: f32 = 24.0;
pub const GAP: f32 = 16.0;
pub const CARD_RADIUS: f32 = 12.0;
pub const CARD_PADDING: f32 = 20.0;

pub const LOGO_SIZE: f32 = 28.0;
pub const LOGO_RADIUS: f32 = 8.0;
pub const NAV_X: f32 = 12.0;
pub const NAV_WIDTH: f32 = 216.0;
pub const NAV_TOP: f32 = 80.0;
pub const NAV_HEIGHT: f32 = 40.0;
pub const NAV_STRIDE: f32 = 44.0;
pub const NAV_RADIUS: f32 = 8.0;
pub const NAV_ICON: f32 = 16.0;
pub const BADGE_ITEM: usize = 6;
pub const BADGE_COUNT: u32 = 3;
pub const USER_RULE_Y: f32 = 720.0;
pub const USER_AVATAR: f32 = 32.0;

pub const TOPBAR_TITLE_X: f32 = 264.0;
pub const SEARCH_X: f32 = 676.0;
pub const SEARCH_WIDTH: f32 = 280.0;
pub const CONTROL_HEIGHT: f32 = 36.0;
pub const EXPORT_X: f32 = 1100.0;
pub const EXPORT_WIDTH: f32 = 96.0;
pub const TOPBAR_AVATAR_X: f32 = 1220.0;

pub const KPI_COUNT: usize = 4;
pub const KPI_HEIGHT: f32 = 112.0;
pub const KPI_WIDTH: f32 = 236.0;
pub const SPARK_BARS: usize = 12;
pub const SPARK_BAR_WIDTH: f32 = 6.0;
pub const SPARK_STEP: f32 = 9.0;

pub const ROW2_HEIGHT: f32 = 320.0;
pub const CHART_WIDTH: f32 = 640.0;
pub const FILTERS_WIDTH: f32 = 336.0;

pub const SEGMENT_WIDTH: f32 = 64.0;
pub const SEGMENT_HEIGHT: f32 = 28.0;
pub const PLOT_X: f32 = 284.0;
pub const PLOT_TOP: f32 = 288.0;
pub const PLOT_BOTTOM: f32 = 516.0;
pub const CHART_BARS: usize = 24;
pub const CHART_SLOT: f32 = 25.0;
pub const GRID_LINES = [_]f32{ 300.0, 354.0, 408.0, 462.0 };

pub const CHECK_TOP: f32 = 272.0;
pub const CHECK_STRIDE: f32 = 32.0;
pub const CHECK_X: f32 = 940.0;
pub const CHECK_SIZE: f32 = 18.0;
pub const COMPARE_Y: f32 = 412.0;
pub const SWITCH_X: f32 = 1196.0;
pub const SWITCH_Y: f32 = 415.0;
pub const SWITCH_WIDTH: f32 = 40.0;
pub const SWITCH_HEIGHT: f32 = 22.0;
pub const BUTTONS_Y: f32 = 480.0;
pub const BUTTON_WIDTH: f32 = 100.0;
pub const RESET_X: f32 = 1024.0;
pub const APPLY_X: f32 = 1136.0;

pub const TABLE_TOP: f32 = 552.0;
pub const TABLE_HEADER_HEIGHT: f32 = 44.0;
pub const ORDER_ROW_HEIGHT: f32 = 52.0;
pub const COL_ORDER: f32 = 24.0;
pub const COL_CUSTOMER: f32 = 140.0;
pub const COL_STATUS: f32 = 440.0;
pub const COL_PROGRESS: f32 = 600.0;
pub const COL_AMOUNT_END: f32 = 968.0;
pub const PROGRESS_WIDTH: f32 = 120.0;
pub const PROGRESS_HEIGHT: f32 = 6.0;
pub const AVATAR: f32 = 28.0;
pub const COLUMNS = [_][]const u8{ "ORDER", "CUSTOMER", "STATUS", "PROGRESS", "AMOUNT" };

pub const SORT_COLUMN: usize = 4;
pub const SORT_X: f32 = 848.0;
pub const SORT_WIDTH: f32 = 120.0;

pub const LIVE_X: f32 = 976.0;
pub const LIVE_Y: f32 = 21.0;
pub const LIVE_INTERVAL_MS: u64 = 100;
pub const SPINNER_X: f32 = 1040.0;
pub const SPINNER_SIZE: f32 = 24.0;
pub const SPINNER_RADIUS: f32 = 6.0;
pub const SPINNER_PERIOD_MS: u64 = 1000;

pub const MENU_X: f32 = 1100.0;
pub const MENU_Y: f32 = 54.0;
pub const MENU_WIDTH: f32 = 160.0;
pub const MENU_PADDING: f32 = 4.0;
pub const MENU_ITEM_HEIGHT: f32 = 36.0;

pub const MESSAGE_GAP: f32 = 12.0;
pub const MESSAGE_PAD_Y: f32 = 16.0;
pub const MESSAGE_PAD_X: f32 = 20.0;
pub const MESSAGE_AVATAR: f32 = 36.0;
pub const MESSAGE_TEXT_X: f32 = 68.0;
pub const MESSAGE_LINE: f32 = 20.0;

pub const EMPTY_TOP: f32 = 72.0;
pub const LIST_ROWS_TOP: f32 = 44.0;

pub const FONT_SIZE: f32 = 14.0;
pub const TITLE_FONT: f32 = 16.0;

pub const PAGE_BG: u32 = 0xf3f4f6;
pub const CARD_BG: u32 = 0xffffff;
pub const TEXT: u32 = 0x111827;
pub const MUTED: u32 = 0x6b7280;
pub const RULE: u32 = 0xe5e7eb;
pub const SHADOW: u32 = 0x111827;

pub const SIDEBAR_BG: u32 = 0x111827;
pub const SIDEBAR_TEXT: u32 = 0xd1d5db;
pub const SIDEBAR_MUTED: u32 = 0x9ca3af;
pub const SIDEBAR_RULE: u32 = 0x1f2937;
pub const NAV_ACTIVE: u32 = 0x1f2937;
pub const NAV_HOVER: u32 = 0x374151;
pub const NAV_ICON_COLOR: u32 = 0x4b5563;
pub const NAV_ICON_ACTIVE: u32 = 0x818cf8;
pub const LOGO: u32 = 0x6366f1;
pub const BADGE_BG: u32 = 0xef4444;

pub const TOPBAR_BG: u32 = 0xffffff;
pub const INPUT_BG: u32 = 0xf9fafb;
pub const INPUT_BORDER: u32 = 0xd1d5db;
pub const PRIMARY: u32 = 0x4f46e5;
pub const PRIMARY_TEXT: u32 = 0xffffff;
pub const SECONDARY_BG: u32 = 0xffffff;
pub const SECONDARY_BORDER: u32 = 0xd1d5db;
pub const USER_COLOR: u32 = 0xf59e0b;

pub const SPARK: u32 = 0xc7d2fe;
pub const UP_BG: u32 = 0xdcfce7;
pub const UP_TEXT: u32 = 0x166534;
pub const DOWN_BG: u32 = 0xfee2e2;
pub const DOWN_TEXT: u32 = 0x991b1b;

pub const SEGMENT_TRACK: u32 = 0xf3f4f6;
pub const GRID: u32 = 0xeef0f3;
pub const BAR: u32 = 0x6366f1;
pub const BAR_PREVIOUS: u32 = 0xc7d2fe;
pub const SWITCH_OFF: u32 = 0xd1d5db;

pub const TABLE_HEADER_BG: u32 = 0xf9fafb;
pub const ROW_RULE: u32 = 0xf3f4f6;
pub const ROW_HOVER: u32 = 0xeef2ff;
pub const TRACK: u32 = 0xe5e7eb;
pub const MENU_HOVER: u32 = 0xf3f4f6;

pub const AVATAR_COLORS = [_]u32{
    0xf87171, 0xfb923c, 0xfbbf24, 0x34d399,
    0x22d3ee, 0x60a5fa, 0xa78bfa, 0xf472b6,
};

pub fn rgb(hex: u32) zui.Color {
    return rgba(hex, 1.0);
}

pub fn rgba(hex: u32, a: f32) zui.Color {
    return .{
        @as(f32, @floatFromInt((hex >> 16) & 0xff)) / 255.0,
        @as(f32, @floatFromInt((hex >> 8) & 0xff)) / 255.0,
        @as(f32, @floatFromInt(hex & 0xff)) / 255.0,
        a,
    };
}

pub const SHADOW_CARD: zui.Shadow = .{
    .color = rgba(SHADOW, 0.10),
    .offset = .{ 0.0, 4.0 },
    .blur = 12.0,
    .spread = 0.0,
};

pub const SHADOW_SMALL: zui.Shadow = .{
    .color = rgba(SHADOW, 0.25),
    .offset = .{ 0.0, 1.0 },
    .blur = 3.0,
    .spread = 0.0,
};

pub const APP_NAME: []const u8 = "Acme Analytics";
pub const USER_NAME: []const u8 = "Ada Lovelace";
pub const USER_ROLE: []const u8 = "Admin";
pub const USER_INITIALS: []const u8 = "AL";
pub const SEARCH_PLACEHOLDER: []const u8 = "Search customers";
pub const EXPORT_LABEL: []const u8 = "Export";
pub const CHART_TITLE: []const u8 = "Revenue";
pub const FILTERS_TITLE: []const u8 = "Filters";
pub const COMPARE_LABEL: []const u8 = "Compare to previous period";
pub const RESET_LABEL: []const u8 = "Reset";
pub const APPLY_LABEL: []const u8 = "Apply";
pub const EMPTY_LABEL: []const u8 = "Nothing here yet";

pub const MENU_ITEMS = [_][]const u8{ "Export CSV", "Export PDF", "Print" };
pub const NAV_ITEMS = [_][]const u8{
    "Overview", "Orders",   "Customers", "Products", "Analytics",
    "Reports",  "Messages", "Settings",  "Help",
};
pub const SEGMENTS = [_][]const u8{ "Day", "Week", "Month" };
pub const MESSAGES_ITEM: usize = BADGE_ITEM;

pub const Page = enum(u8) { overview, messages, empty };

pub fn pageOf(item: usize) Page {
    return switch (item) {
        0 => .overview,
        MESSAGES_ITEM => .messages,
        else => .empty,
    };
}

pub const Kpi = struct {
    label: []const u8,
    value: []const u8,
    delta: []const u8,
    up: bool,
    spark: [SPARK_BARS]f32,
};

pub const KPIS = [KPI_COUNT]Kpi{
    .{
        .label = "Total revenue",
        .value = "$84,254",
        .delta = "+12.4%",
        .up = true,
        .spark = .{ 14, 18, 16, 22, 20, 26, 24, 30, 28, 34, 38, 44 },
    },
    .{
        .label = "Active users",
        .value = "2,431",
        .delta = "+4.1%",
        .up = true,
        .spark = .{ 20, 22, 18, 24, 26, 22, 28, 30, 26, 32, 30, 34 },
    },
    .{
        .label = "Conversion",
        .value = "3.28%",
        .delta = "-0.6%",
        .up = false,
        .spark = .{ 36, 34, 38, 30, 32, 28, 30, 24, 26, 22, 20, 18 },
    },
    .{
        .label = "Avg. order",
        .value = "$94.12",
        .delta = "+1.9%",
        .up = true,
        .spark = .{ 24, 26, 22, 28, 24, 30, 28, 26, 32, 30, 34, 32 },
    },
};

pub fn thousands(buf: []u8, value: u64) []const u8 {
    var raw_buf: [32]u8 = undefined;
    const raw = std.fmt.bufPrint(&raw_buf, "{d}", .{value}) catch return "";
    const commas = (raw.len - 1) / 3;
    const total = raw.len + commas;
    var out_i = total;
    var raw_i = raw.len;
    var group: usize = 0;
    while (raw_i > 0) {
        raw_i -= 1;
        out_i -= 1;
        buf[out_i] = raw[raw_i];
        group += 1;
        if (group == 3 and raw_i > 0) {
            out_i -= 1;
            buf[out_i] = ',';
            group = 0;
        }
    }
    return buf[0..total];
}

pub fn kpiValue(buf: []u8, k: usize, tick: u64) []const u8 {
    if (tick == 0) return KPIS[k].value;
    const step = (tick * 37 + @as(u64, k) * 11) % 97;
    var num_buf: [32]u8 = undefined;
    return switch (k) {
        0 => std.fmt.bufPrint(buf, "${s}", .{thousands(&num_buf, 84_000 + step * 13)}) catch "",
        1 => blk: {
            const s = thousands(&num_buf, 2_400 + step);
            @memcpy(buf[0..s.len], s);
            break :blk buf[0..s.len];
        },
        2 => std.fmt.bufPrint(buf, "3.{d:0>2}%", .{step}) catch "",
        else => std.fmt.bufPrint(buf, "${d}.{d:0>2}", .{ 90 + step % 9, step }) catch "",
    };
}

pub fn barHeight(series: usize, i: usize) f32 {
    const wave = [_]f32{ 0, 22, 48, 70, 88, 96, 90, 74, 52, 30, 12, 4 };
    const base = wave[(i + series * 3) % wave.len];
    const jitter: f32 = @floatFromInt((i * 37 + series * 53) % 41);
    return 40.0 + base + jitter + 20.0 * @as(f32, @floatFromInt(series));
}

pub fn previousHeight(series: usize, i: usize) f32 {
    return @round(barHeight(series, (i + 5) % CHART_BARS) * 0.8);
}

pub const Status = enum(u8) {
    paid = 0,
    refunded = 1,
    shipped = 2,
    pending = 3,

    pub const ALL = [_]Status{ .paid, .pending, .shipped, .refunded };

    pub fn label(self: Status) []const u8 {
        return switch (self) {
            .paid => "Paid",
            .refunded => "Refunded",
            .shipped => "Shipped",
            .pending => "Pending",
        };
    }

    pub fn colors(self: Status) struct { bg: u32, fg: u32 } {
        return switch (self) {
            .paid => .{ .bg = 0xdcfce7, .fg = 0x166534 },
            .refunded => .{ .bg = 0xfee2e2, .fg = 0x991b1b },
            .shipped => .{ .bg = 0xdbeafe, .fg = 0x1e40af },
            .pending => .{ .bg = 0xfef3c7, .fg = 0x92400e },
        };
    }

    pub fn filterRow(self: Status) usize {
        return switch (self) {
            .paid => 0,
            .pending => 1,
            .shipped => 2,
            .refunded => 3,
        };
    }
};

pub const FIRST_NAMES = [_][]const u8{
    "Olivia", "Liam",  "Emma",  "Noah",  "Ava",   "Elias", "Mia",   "Lucas",
    "Sofia",  "Mateo", "Clara", "Jonas", "Lea",   "Felix", "Hanna", "Theo",
};

pub const LAST_NAMES = [_][]const u8{
    "Schmidt", "Garcia", "Nguyen", "Okafor", "Rossi", "Kowalski", "Silva",
    "Tanaka",  "Dubois", "Moreau", "Larsen", "Novak", "Petrov",
};

pub const Order = struct {
    number: u32,
    number_buf: [16]u8 = undefined,
    number_len: u8 = 0,
    customer_buf: [32]u8 = undefined,
    customer_len: u8 = 0,
    initials: [2]u8 = undefined,
    amount_buf: [20]u8 = undefined,
    amount_len: u8 = 0,
    avatar: u32,
    status: Status,
    progress: u32,
    cents: u64,

    pub fn numberText(self: *const Order) []const u8 {
        return self.number_buf[0..self.number_len];
    }

    pub fn customerText(self: *const Order) []const u8 {
        return self.customer_buf[0..self.customer_len];
    }

    pub fn initialsText(self: *const Order) []const u8 {
        return self.initials[0..2];
    }

    pub fn amountText(self: *const Order) []const u8 {
        return self.amount_buf[0..self.amount_len];
    }
};

pub fn centsOf(i: usize) u64 {
    return ((@as(u64, i) * 7919) % 500_000) + 1_000;
}

pub fn makeOrder(i: usize) Order {
    const first = FIRST_NAMES[(i * 7) % FIRST_NAMES.len];
    const last = LAST_NAMES[(i * 5 + i / 3) % LAST_NAMES.len];
    const cycle = [_]Status{ .paid, .refunded, .shipped, .pending };
    const status = cycle[i % 4];
    const num: u32 = 10200 + @as(u32, @intCast(i));
    const c_val = centsOf(i);
    var o: Order = .{
        .number = num,
        .avatar = AVATAR_COLORS[(i * 5) % AVATAR_COLORS.len],
        .status = status,
        .progress = @intCast((i * 37) % 101),
        .cents = c_val,
    };
    const ns = std.fmt.bufPrint(&o.number_buf, "#{d}", .{num}) catch "";
    o.number_len = @intCast(ns.len);
    const cs = std.fmt.bufPrint(&o.customer_buf, "{s} {s}", .{ first, last }) catch "";
    o.customer_len = @intCast(cs.len);
    o.initials = .{ first[0], last[0] };
    var tbuf: [24]u8 = undefined;
    const dollars = thousands(&tbuf, c_val / 100);
    const am = std.fmt.bufPrint(&o.amount_buf, "${s}.{d:0>2}", .{ dollars, c_val % 100 }) catch "";
    o.amount_len = @intCast(am.len);
    return o;
}

fn orderDesc(_: void, a: Order, b: Order) bool {
    return a.cents > b.cents;
}

fn indexDesc(_: void, a: u32, b: u32) bool {
    return centsOf(a) > centsOf(b);
}

fn descPrefixN(comptime B: usize, hist: *[B]u32) void {
    var sum: u32 = 0;
    var b: usize = B;
    while (b > 0) {
        b -= 1;
        const n = hist[b];
        hist[b] = sum;
        sum += n;
    }
}

fn scatterPacked256(src: []const u32, dst: []u32, pos: *[256]u32, unmask: bool) void {
    var buf: [256][16]u32 = undefined;
    var cnt: [256]u8 = @splat(0);
    for (src) |p| {
        const b: usize = (p >> 20) & 255;
        const c = cnt[b];
        buf[b][c] = if (unmask) (p & 0xfffff) else p;
        if (c == 15) {
            const at = pos[b];
            @memcpy(dst[at .. at + 16], &buf[b]);
            pos[b] = at + 16;
            cnt[b] = 0;
        } else {
            cnt[b] = c + 1;
        }
    }
    for (0..256) |b| {
        const c = cnt[b];
        if (c > 0) {
            const at = pos[b];
            @memcpy(dst[at .. at + c], buf[b][0..c]);
            pos[b] = at + c;
        }
    }
}

fn scatterFinal16(src: []const u32, out: []u32, pos: *[16]u32) void {
    var buf: [16][16]u32 = undefined;
    var cnt: [16]u8 = @splat(0);
    for (src) |p| {
        const b: usize = p >> 28;
        const c = cnt[b];
        buf[b][c] = p & 0xfffff;
        if (c == 15) {
            const at = pos[b];
            @memcpy(out[at .. at + 16], &buf[b]);
            pos[b] = at + 16;
            cnt[b] = 0;
        } else {
            cnt[b] = c + 1;
        }
    }
    for (0..16) |b| {
        const c = cnt[b];
        if (c > 0) {
            const at = pos[b];
            @memcpy(out[at .. at + c], buf[b][0..c]);
            pos[b] = at + c;
        }
    }
}

fn scatterIdx256(keys: []const u32, src: []const u32, dst: []u32, pos: *[256]u32, shift: u5) void {
    var buf: [256][16]u32 = undefined;
    var cnt: [256]u8 = @splat(0);
    for (src) |idx| {
        const b: usize = (keys[idx] >> shift) & 255;
        const c = cnt[b];
        buf[b][c] = idx;
        if (c == 15) {
            const at = pos[b];
            @memcpy(dst[at .. at + 16], &buf[b]);
            pos[b] = at + 16;
            cnt[b] = 0;
        } else {
            cnt[b] = c + 1;
        }
    }
    for (0..256) |b| {
        const c = cnt[b];
        if (c > 0) {
            const at = pos[b];
            @memcpy(dst[at .. at + c], buf[b][0..c]);
            pos[b] = at + c;
        }
    }
}

fn scatterPacked1024(src: []const u32, dst: []u32, pos: *[1024]u32) void {
    var buf: [1024][8]u32 = undefined;
    var cnt: [1024]u8 = @splat(0);
    for (src) |v| {
        const b: usize = v >> 20;
        const c = cnt[b];
        buf[b][c] = v & 0xfffff;
        if (c == 7) {
            const at = pos[b];
            @memcpy(dst[at .. at + 8], &buf[b]);
            pos[b] = at + 8;
            cnt[b] = 0;
        } else {
            cnt[b] = c + 1;
        }
    }
    for (0..1024) |b| {
        const c = cnt[b];
        if (c > 0) @memcpy(dst[pos[b] .. pos[b] + c], buf[b][0..c]);
    }
}

pub fn sortByU32KeyDesc(keys: []const u32, out: []u32, scratch: []u32) void {
    const n = keys.len;
    if (n <= 1) {
        if (n == 1) out[0] = 0;
        return;
    }
    if (n <= (1 << 20)) {
        var c0: [1024]u32 = @splat(0);
        var c1: [1024]u32 = @splat(0);
        var max_k: u32 = 0;
        for (keys) |k| {
            if (k > max_k) max_k = k;
            if (k < (1 << 20)) {
                c0[k & 1023] += 1;
                c1[k >> 10] += 1;
            }
        }
        if (max_k < (1 << 20)) {
            descPrefixN(1024, &c0);
            if (max_k < 1024) {
                var buf: [1024][8]u32 = undefined;
                var cnt: [1024]u8 = @splat(0);
                for (keys, 0..) |k, i| {
                    const b: usize = k & 1023;
                    const c = cnt[b];
                    buf[b][c] = @intCast(i);
                    if (c == 7) {
                        const at = c0[b];
                        @memcpy(out[at .. at + 8], &buf[b]);
                        c0[b] = at + 8;
                        cnt[b] = 0;
                    } else {
                        cnt[b] = c + 1;
                    }
                }
                for (0..1024) |b| {
                    const c = cnt[b];
                    if (c > 0) @memcpy(out[c0[b] .. c0[b] + c], buf[b][0..c]);
                }
                return;
            }
            descPrefixN(1024, &c1);
            var buf: [1024][8]u32 = undefined;
            var cnt: [1024]u8 = @splat(0);
            for (keys, 0..) |k, i| {
                const b: usize = k & 1023;
                const c = cnt[b];
                buf[b][c] = ((k >> 10) << 20) | @as(u32, @intCast(i));
                if (c == 7) {
                    const at = c0[b];
                    @memcpy(scratch[at .. at + 8], &buf[b]);
                    c0[b] = at + 8;
                    cnt[b] = 0;
                } else {
                    cnt[b] = c + 1;
                }
            }
            for (0..1024) |b| {
                const c = cnt[b];
                if (c > 0) @memcpy(scratch[c0[b] .. c0[b] + c], buf[b][0..c]);
            }
            scatterPacked1024(scratch[0..n], out[0..n], &c1);
            return;
        }
    }
    var h0: [256]u32 = @splat(0);
    var h1: [256]u32 = @splat(0);
    var h2: [256]u32 = @splat(0);
    var h3: [256]u32 = @splat(0);
    var max_k: u32 = 0;
    for (keys) |k| {
        if (k > max_k) max_k = k;
        h0[k & 255] += 1;
        h1[(k >> 8) & 255] += 1;
        h2[(k >> 16) & 255] += 1;
        h3[k >> 24] += 1;
    }
    const passes: usize = if (max_k >= (@as(u32, 1) << 24))
        4
    else if (max_k >= (@as(u32, 1) << 16))
        3
    else if (max_k >= (@as(u32, 1) << 8))
        2
    else
        1;
    descPrefixN(256, &h0);
    if (passes == 1) {
        var buf: [256][16]u32 = undefined;
        var cnt: [256]u8 = @splat(0);
        for (keys, 0..) |k, i| {
            const b: usize = k & 255;
            const c = cnt[b];
            buf[b][c] = @intCast(i);
            if (c == 15) {
                const at = h0[b];
                @memcpy(out[at .. at + 16], &buf[b]);
                h0[b] = at + 16;
                cnt[b] = 0;
            } else {
                cnt[b] = c + 1;
            }
        }
        for (0..256) |b| {
            const c = cnt[b];
            if (c > 0) @memcpy(out[h0[b] .. h0[b] + c], buf[b][0..c]);
        }
        return;
    }
    descPrefixN(256, &h1);
    if (n <= (1 << 20) and max_k < (1 << 20)) {
        const first_dst = if (passes == 3) out[0..n] else scratch[0..n];
        var buf: [256][16]u32 = undefined;
        var cnt: [256]u8 = @splat(0);
        for (keys, 0..) |k, i| {
            const b: usize = k & 255;
            const c = cnt[b];
            buf[b][c] = ((k >> 8) << 20) | @as(u32, @intCast(i));
            if (c == 15) {
                const at = h0[b];
                @memcpy(first_dst[at .. at + 16], &buf[b]);
                h0[b] = at + 16;
                cnt[b] = 0;
            } else {
                cnt[b] = c + 1;
            }
        }
        for (0..256) |b| {
            const c = cnt[b];
            if (c > 0) @memcpy(first_dst[h0[b] .. h0[b] + c], buf[b][0..c]);
        }
        if (passes == 2) {
            scatterPacked256(scratch[0..n], out[0..n], &h1, true);
        } else {
            var h2_16: [16]u32 = h2[0..16].*;
            descPrefixN(16, &h2_16);
            scatterPacked256(out[0..n], scratch[0..n], &h1, false);
            scatterFinal16(scratch[0..n], out[0..n], &h2_16);
        }
        return;
    }
    descPrefixN(256, &h2);
    descPrefixN(256, &h3);
    const first_dst = if ((passes & 1) == 1) out[0..n] else scratch[0..n];
    var buf: [256][16]u32 = undefined;
    var cnt: [256]u8 = @splat(0);
    for (keys, 0..) |k, i| {
        const b: usize = k & 255;
        const c = cnt[b];
        buf[b][c] = @intCast(i);
        if (c == 15) {
            const at = h0[b];
            @memcpy(first_dst[at .. at + 16], &buf[b]);
            h0[b] = at + 16;
            cnt[b] = 0;
        } else {
            cnt[b] = c + 1;
        }
    }
    for (0..256) |b| {
        const c = cnt[b];
        if (c > 0) @memcpy(first_dst[h0[b] .. h0[b] + c], buf[b][0..c]);
    }
    var src = first_dst;
    var dst = if (first_dst.ptr == out.ptr) scratch[0..n] else out[0..n];
    const hist_ptrs = [_]*[256]u32{ &h0, &h1, &h2, &h3 };
    for (1..passes) |p| {
        scatterIdx256(keys, src, dst, hist_ptrs[p], @intCast(p * 8));
        const tmp = src;
        src = dst;
        dst = tmp;
    }
}

pub fn fillListOrder(keys: []const u32, out: []u32, scratch: []u32, sorted: bool) void {
    if (sorted) {
        sortByU32KeyDesc(keys, out, scratch);
        return;
    }
    for (out, 0..) |*slot, i| slot.* = @intCast(i);
}

pub fn buildOrders(gpa: std.mem.Allocator, count: usize, sorted: bool) ![]Order {
    const list = try gpa.alloc(Order, count);
    for (list, 0..) |*slot, i| slot.* = makeOrder(i);
    if (sorted) std.sort.block(Order, list, {}, orderDesc);
    return list;
}

pub fn buildListOrder(gpa: std.mem.Allocator, count: usize, sorted: bool) ![]u32 {
    const idx = try gpa.alloc(u32, count);
    if (!sorted) {
        for (idx, 0..) |*slot, i| slot.* = @intCast(i);
        return idx;
    }
    const keys = try gpa.alloc(u32, count);
    defer gpa.free(keys);
    for (keys, 0..) |*k, i| k.* = @intCast(centsOf(i));
    const scratch = try gpa.alloc(u32, count);
    defer gpa.free(scratch);
    fillListOrder(keys, idx, scratch, true);
    return idx;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var matched = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(needle[j])) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

pub fn isVisible(o: *const Order, shown: [4]bool, search: []const u8) bool {
    if (!shown[o.status.filterRow()]) return false;
    if (search.len == 0) return true;
    return containsIgnoreCase(o.customerText(), search);
}

const SENTENCE_6A = "The new dashboard loads much faster on the old laptops, ";
const SENTENCE_6B = "which the support team noticed at once.";
const SENTENCE_10A = "Conversion went down after the redesign of the checkout, ";
const SENTENCE_10B = "so we are testing the old layout again.";

pub const SENTENCES = [_][]const u8{
    "The export for last quarter is ready and I attached the summary to the ticket.",
    "Could you take another look at the numbers for the northern region before the call?",
    "We shipped the fix this morning.",
    "Refunds are up a little this week, mostly from one campaign that ran with the wrong price.",
    "Thanks, that works for me.",
    "I moved the review to Thursday so that everyone from the warehouse team can join us.",
    SENTENCE_6A ++ SENTENCE_6B,
    "Please confirm the address.",
    "Two orders are still waiting for the customs papers and should go out early next week.",
    "Let me know if anything is missing.",
    SENTENCE_10A ++ SENTENCE_10B,
    "Great work on the launch!",
};

pub const Message = struct {
    author_buf: [32]u8 = undefined,
    author_len: u8 = 0,
    initials: [2]u8 = undefined,
    avatar: u32,
    time_buf: [8]u8 = undefined,
    time_len: u8 = 0,
    body_buf: [320]u8 = undefined,
    body_len: u16 = 0,

    pub fn authorText(self: *const Message) []const u8 {
        return self.author_buf[0..self.author_len];
    }

    pub fn initialsText(self: *const Message) []const u8 {
        return self.initials[0..2];
    }

    pub fn timeText(self: *const Message) []const u8 {
        return self.time_buf[0..self.time_len];
    }

    pub fn bodyText(self: *const Message) []const u8 {
        return self.body_buf[0..self.body_len];
    }
};

pub fn makeMessage(i: usize) Message {
    const first = FIRST_NAMES[(i * 3 + 1) % FIRST_NAMES.len];
    const last = LAST_NAMES[(i * 7 + 2) % LAST_NAMES.len];
    var m: Message = .{
        .avatar = AVATAR_COLORS[(i * 3) % AVATAR_COLORS.len],
    };
    const as = std.fmt.bufPrint(&m.author_buf, "{s} {s}", .{ first, last }) catch "";
    m.author_len = @intCast(as.len);
    m.initials = .{ first[0], last[0] };
    const ts = std.fmt.bufPrint(
        &m.time_buf,
        "{d:0>2}:{d:0>2}",
        .{ 8 + (i / 6) % 10, (i * 7) % 60 },
    ) catch "";
    m.time_len = @intCast(ts.len);
    var pos: usize = 0;
    const count = (i % 3) + 1;
    for (0..count) |k| {
        if (k > 0) {
            m.body_buf[pos] = ' ';
            pos += 1;
        }
        const s = SENTENCES[(i * 5 + k * 7) % SENTENCES.len];
        @memcpy(m.body_buf[pos .. pos + s.len], s);
        pos += s.len;
    }
    m.body_len = @intCast(pos);
    return m;
}

pub fn buildMessages(gpa: std.mem.Allocator, count: usize) ![]Message {
    const list = try gpa.alloc(Message, count);
    for (list, 0..) |*slot, i| slot.* = makeMessage(i);
    return list;
}

test "cli parsing matches shared cli.rs" {
    const t = std.testing;
    try t.expectEqual(Scenario{ .app = DEFAULT_ROWS }, try parseCli(&.{}));
    try t.expectEqual(
        Scenario{ .list = 10000 },
        try parseCli(&.{ "--scenario", "list", "--rows", "10000" }),
    );
    try t.expectEqual(
        Scenario{ .app = 30 },
        try parseCli(&.{ "--scenario=app", "--rows=30" }),
    );
    try t.expectError(error.MissingValue, parseCli(&.{"--rows"}));
    try t.expectError(error.BadNumber, parseCli(&.{ "--rows", "x" }));
    try t.expectError(error.UnknownScenario, parseCli(&.{ "--scenario", "menu" }));
    try t.expectError(error.UnknownArgument, parseCli(&.{"-v"}));
}

test "orders, kpis, messages and sorting match dashboard.rs" {
    const t = std.testing;
    const o1 = makeOrder(1);
    try t.expectEqual(Status.refunded, o1.status);
    try t.expectEqualStrings("#10201", o1.numberText());
    const o0 = makeOrder(0);
    try t.expectEqualStrings("$10.00", o0.amountText());
    const o130 = makeOrder(130);
    try t.expectEqualStrings("$304.70", o130.amountText());
    const o63 = makeOrder(63);
    try t.expectEqualStrings("$4,998.97", o63.amountText());

    try t.expect(isVisible(&o1, .{ true, true, true, true }, ""));
    try t.expect(!isVisible(&o1, .{ true, true, true, false }, ""));
    try t.expect(isVisible(&o1, .{ true, true, true, true }, o1.customerText()[0..3]));
    try t.expect(!isVisible(&o1, .{ true, true, true, true }, "zzz"));

    var kbuf: [32]u8 = undefined;
    try t.expectEqualStrings("$84,481", kpiValue(&kbuf, 0, 1));
    try t.expectEqualStrings("$84,254", kpiValue(&kbuf, 0, 0));

    const m0 = makeMessage(0);
    try t.expectEqualStrings("08:00", m0.timeText());
    try t.expectEqual(Page.messages, pageOf(MESSAGES_ITEM));
    try t.expectEqual(Page.overview, pageOf(0));
    try t.expectEqual(Page.empty, pageOf(3));

    const sorted_orders = try buildOrders(t.allocator, 200, true);
    defer t.allocator.free(sorted_orders);
    const sorted_idx = try buildListOrder(t.allocator, 200, true);
    defer t.allocator.free(sorted_idx);
    for (sorted_orders, sorted_idx) |ord, idx| {
        try t.expectEqual(ord.number - 10200, idx);
    }

    const big_n: usize = 600_000;
    const ref_idx = try t.allocator.alloc(u32, big_n);
    defer t.allocator.free(ref_idx);
    for (ref_idx, 0..) |*slot, i| slot.* = @intCast(i);
    std.sort.block(u32, ref_idx, {}, indexDesc);
    const radix_keys = try t.allocator.alloc(u32, big_n);
    defer t.allocator.free(radix_keys);
    for (radix_keys, 0..) |*k, i| k.* = @intCast(centsOf(i));
    const radix_idx = try t.allocator.alloc(u32, big_n);
    defer t.allocator.free(radix_idx);
    const radix_tmp = try t.allocator.alloc(u32, big_n);
    defer t.allocator.free(radix_tmp);
    fillListOrder(radix_keys, radix_idx, radix_tmp, true);
    try t.expectEqualSlices(u32, ref_idx, radix_idx);
}

test "zui-kit unicode search and feature profile" {
    const t = std.testing;
    const o = makeOrder(1);
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const lowered = try kit.unicode.lower(arena.allocator(), o.customerText());
    try t.expect(kit.unicode.allWords(lowered[0..3], lowered));
    try t.expect(!kit.unicode.allWords("zzz", lowered));
    _ = kit.features.active.lean;
}
