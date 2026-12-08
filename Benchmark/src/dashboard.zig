// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const kit = @import("zui_kit");
const zui = kit.zui;
const spec = @import("spec.zig");
const text_mod = @import("text.zig");

const TextEngine = text_mod.TextEngine;
const Weight = text_mod.Weight;
const Align = text_mod.Align;

const XKB_KEY_BACKSPACE: u32 = 0xff08;
const SCROLL_TAG: zui.Tag = 1;
const CLEAR: zui.Color = .{ 0, 0, 0, 0 };

fn boxRect(x: f32, y: f32, w: f32, h: f32) zui.Rect {
    return .{ .x = x, .y = y, .w = w, .h = h };
}

pub const Hover = union(enum) {
    none,
    nav: usize,
    row: usize,
    menu: usize,

    pub fn eql(a: Hover, b: Hover) bool {
        return std.meta.eql(a, b);
    }
};

pub const App = struct {
    gpa: std.mem.Allocator,
    scenario: spec.Scenario,
    orders: []spec.Order = &.{},
    order_cents: []u32 = &.{},
    order_perm: []u32 = &.{},
    order_scratch: []u32 = &.{},
    list_indices: []u32 = &.{},
    list_cents: []u32 = &.{},
    list_scratch: []u32 = &.{},
    messages: []spec.Message = &.{},
    visible_indices: std.ArrayList(u32) = .empty,
    msg_lines: std.ArrayList([]const u8) = .empty,
    sorted: bool = false,
    active_nav: usize = 0,
    search_buf: [128]u8 = undefined,
    search_len: usize = 0,
    search_focused: bool = false,
    live_on: bool = false,
    live_start_ns: u64 = 0,
    segment: usize = 0,
    compare: bool = false,
    shown: [4]bool = .{ true, true, true, true },
    menu_open: bool = false,
    scroll_y: [spec.NAV_ITEMS.len]f64 = @splat(0.0),
    content_height: f64 = 800.0,
    hover: Hover = .none,
    dirty_upper: bool = true,
    dirty_body: bool = true,
    dirty_chrome: bool = true,
    dirty_overlay: bool = true,
    scroll_dirty: bool = false,
    orders_stale: bool = false,
    last_w: f32 = 0.0,
    last_h: f32 = 0.0,
    last_live_tick: u64 = 0,
    kpi_tick_dirty: bool = false,
    search_box_dirty: bool = false,

    pub fn init(gpa: std.mem.Allocator, scenario: spec.Scenario) !App {
        var self: App = .{ .gpa = gpa, .scenario = scenario };
        switch (scenario) {
            .app => |n| {
                self.orders = try spec.buildOrders(gpa, n, false);
                self.order_cents = try gpa.alloc(u32, n);
                for (self.orders, self.order_cents) |o, *c| c.* = @intCast(o.cents);
                self.order_perm = try gpa.alloc(u32, n);
                self.order_scratch = try gpa.alloc(u32, n);
                spec.fillListOrder(self.order_cents, self.order_perm, self.order_scratch, false);
                self.messages = try spec.buildMessages(gpa, n);
                try self.refreshVisible();
            },
            .list => |n| {
                self.list_indices = try gpa.alloc(u32, n);
                self.list_cents = try gpa.alloc(u32, n);
                for (self.list_cents, 0..) |*c, i| c.* = @intCast(spec.centsOf(i));
                self.list_scratch = try gpa.alloc(u32, n);
                spec.fillListOrder(self.list_cents, self.list_indices, self.list_scratch, false);
                self.content_height = @as(f64, @floatFromInt(n)) * spec.ORDER_ROW_HEIGHT;
            },
        }
        return self;
    }

    pub fn deinit(self: *App) void {
        if (self.orders.len > 0) self.gpa.free(self.orders);
        if (self.order_cents.len > 0) self.gpa.free(self.order_cents);
        if (self.order_perm.len > 0) self.gpa.free(self.order_perm);
        if (self.order_scratch.len > 0) self.gpa.free(self.order_scratch);
        if (self.list_indices.len > 0) self.gpa.free(self.list_indices);
        if (self.list_cents.len > 0) self.gpa.free(self.list_cents);
        if (self.list_scratch.len > 0) self.gpa.free(self.list_scratch);
        if (self.messages.len > 0) self.gpa.free(self.messages);
        self.visible_indices.deinit(self.gpa);
        self.msg_lines.deinit(self.gpa);
    }

    pub fn background(self: *const App) zui.Color {
        return switch (self.scenario) {
            .app => spec.rgb(spec.PAGE_BG),
            .list => spec.rgb(spec.CARD_BG),
        };
    }

    fn searchText(self: *const App) []const u8 {
        return self.search_buf[0..self.search_len];
    }

    fn refreshVisible(self: *App) !void {
        self.visible_indices.clearRetainingCapacity();
        try self.visible_indices.ensureTotalCapacity(self.gpa, self.order_perm.len);
        const q = self.searchText();
        for (self.order_perm) |ord_idx| {
            if (spec.isVisible(&self.orders[ord_idx], self.shown, q)) {
                self.visible_indices.appendAssumeCapacity(ord_idx);
            }
        }
    }

    fn rebuildOrders(self: *App) void {
        spec.fillListOrder(self.order_cents, self.order_perm, self.order_scratch, self.sorted);
        self.refreshVisible() catch {};
    }

    fn rebuildList(self: *App) void {
        spec.fillListOrder(self.list_cents, self.list_indices, self.list_scratch, self.sorted);
    }

    fn resetFilters(self: *App) void {
        self.shown = .{ true, true, true, true };
        self.compare = false;
        self.segment = 0;
        self.search_len = 0;
        if (self.sorted) {
            self.sorted = false;
            self.rebuildOrders();
        } else {
            self.refreshVisible() catch {};
        }
        self.dirty_chrome = true;
        self.dirty_upper = true;
        self.dirty_body = true;
        self.scroll_dirty = true;
        self.orders_stale = false;
    }

    pub fn onLiveFrame(self: *App, now_ns: u64) void {
        self.dirty_chrome = true;
        const step = spec.LIVE_INTERVAL_MS * std.time.ns_per_ms;
        const tick = (now_ns -| self.live_start_ns) / step;
        if (tick != self.last_live_tick) {
            self.last_live_tick = tick;
            self.dirty_upper = true;
            self.kpi_tick_dirty = true;
        }
    }

    pub fn updateHover(
        self: *App,
        x: f32,
        y: f32,
        inside: bool,
        win_w: f32,
        win_h: f32,
    ) bool {
        const next = self.hitHover(x, y, inside, win_w, win_h);
        if (Hover.eql(self.hover, next)) return false;
        const prev = self.hover;
        self.hover = next;
        if (prev == .nav or next == .nav) self.dirty_chrome = true;
        if (prev == .row or next == .row) self.dirty_upper = true;
        if (prev == .menu or next == .menu) self.dirty_overlay = true;
        return true;
    }

    fn hitHover(
        self: *const App,
        x: f32,
        y: f32,
        inside: bool,
        win_w: f32,
        win_h: f32,
    ) Hover {
        if (!inside) return .none;
        if (self.scenario == .list) {
            if (y < spec.LIST_ROWS_TOP or y >= win_h or x < 0.0 or x >= win_w) return .none;
            const doc_y = @as(f64, y - spec.LIST_ROWS_TOP) + self.scroll_y[0];
            if (doc_y < 0.0) return .none;
            const r: usize = @intFromFloat(@floor(doc_y / spec.ORDER_ROW_HEIGHT));
            if (r < self.scenario.count()) return .{ .row = r };
            return .none;
        }
        const dx = win_w - spec.WINDOW_W;
        if (self.menu_open) {
            const mx = spec.MENU_X + dx;
            const mh = 2.0 * spec.MENU_PADDING + 3.0 * spec.MENU_ITEM_HEIGHT;
            if (inRect(x, y, mx, spec.MENU_Y, spec.MENU_WIDTH, mh)) {
                const ry = y - (spec.MENU_Y + spec.MENU_PADDING);
                if (ry >= 0.0) {
                    const idx: usize = @intFromFloat(@floor(ry / spec.MENU_ITEM_HEIGHT));
                    if (idx < spec.MENU_ITEMS.len) return .{ .menu = idx };
                }
                return .none;
            }
        }
        if (x >= 0.0 and x < spec.SIDEBAR_WIDTH) {
            for (0..spec.NAV_ITEMS.len) |i| {
                const ny = spec.NAV_TOP + @as(f32, @floatFromInt(i)) * spec.NAV_STRIDE;
                if (inRect(x, y, spec.NAV_X, ny, spec.NAV_WIDTH, spec.NAV_HEIGHT)) {
                    return .{ .nav = i };
                }
            }
            return .none;
        }
        if (spec.pageOf(self.active_nav) == .overview and
            x >= spec.SIDEBAR_WIDTH and y >= spec.TOPBAR_HEIGHT and y < win_h)
        {
            const content_w = @max(100.0, win_w - spec.SIDEBAR_WIDTH - 2.0 * spec.CONTENT_PADDING);
            const card_x = spec.SIDEBAR_WIDTH + spec.CONTENT_PADDING;
            const rows_top = spec.TABLE_TOP + spec.TABLE_HEADER_HEIGHT;
            const doc_y = @as(f64, y) + self.scroll_y[self.active_nav];
            if (x >= card_x and x < card_x + content_w and doc_y >= rows_top) {
                const r: usize = @intFromFloat(@floor((doc_y - rows_top) / spec.ORDER_ROW_HEIGHT));
                if (r < self.visible_indices.items.len) return .{ .row = r };
            }
        }
        return .none;
    }

    pub fn handleClick(
        self: *App,
        x: f32,
        y: f32,
        win_w: f32,
        win_h: f32,
        now_ns: u64,
    ) bool {
        _ = win_h;
        if (self.scenario == .list) {
            const col_end = win_w - 24.0;
            const sort_x = col_end - spec.SORT_WIDTH;
            if (inRect(x, y, sort_x, 0.0, spec.SORT_WIDTH, spec.TABLE_HEADER_HEIGHT)) {
                self.sorted = !self.sorted;
                self.rebuildList();
                return true;
            }
            return false;
        }
        const dx = win_w - spec.WINDOW_W;
        const export_x = spec.EXPORT_X + dx;
        var changed = false;
        if (self.menu_open) {
            const mh = 2.0 * spec.MENU_PADDING + 3.0 * spec.MENU_ITEM_HEIGHT;
            if (inRect(x, y, export_x, 14.0, spec.EXPORT_WIDTH, spec.CONTROL_HEIGHT) or
                inRect(x, y, export_x, spec.MENU_Y, spec.MENU_WIDTH, mh))
            {
                self.menu_open = false;
                self.dirty_overlay = true;
                return true;
            }
            self.menu_open = false;
            self.dirty_overlay = true;
            changed = true;
        }
        if (x >= spec.SIDEBAR_WIDTH and y < spec.TOPBAR_HEIGHT) {
            const sx = spec.SEARCH_X + dx;
            if (inRect(x, y, sx, 14.0, spec.SEARCH_WIDTH, spec.CONTROL_HEIGHT)) {
                if (!self.search_focused) {
                    self.search_focused = true;
                    self.dirty_chrome = true;
                    return true;
                }
                return changed;
            }
            if (self.search_focused) {
                self.search_focused = false;
                self.dirty_chrome = true;
                changed = true;
            }
            const lx = spec.LIVE_X + dx;
            if (inRect(x, y, lx, spec.LIVE_Y, spec.SWITCH_WIDTH, spec.SWITCH_HEIGHT)) {
                self.live_on = !self.live_on;
                if (self.live_on) self.live_start_ns = now_ns;
                self.last_live_tick = 0;
                self.dirty_chrome = true;
                self.dirty_upper = true;
                return true;
            }
            if (inRect(x, y, export_x, 14.0, spec.EXPORT_WIDTH, spec.CONTROL_HEIGHT)) {
                self.menu_open = true;
                self.dirty_overlay = true;
                return true;
            }
            return changed;
        }
        if (self.search_focused) {
            self.search_focused = false;
            self.dirty_chrome = true;
            changed = true;
        }
        if (x < spec.SIDEBAR_WIDTH) {
            for (0..spec.NAV_ITEMS.len) |i| {
                const ny = spec.NAV_TOP + @as(f32, @floatFromInt(i)) * spec.NAV_STRIDE;
                if (inRect(x, y, spec.NAV_X, ny, spec.NAV_WIDTH, spec.NAV_HEIGHT)) {
                    if (self.active_nav != i) {
                        self.active_nav = i;
                        self.dirty_chrome = true;
                        self.dirty_upper = true;
                        self.dirty_body = true;
                        self.scroll_dirty = true;
                        return true;
                    }
                    return changed;
                }
            }
            return changed;
        }
        if (spec.pageOf(self.active_nav) == .overview and y >= spec.TOPBAR_HEIGHT) {
            const doc_y: f32 = @floatCast(@as(f64, y) + self.scroll_y[self.active_nav]);
            const content_w = @max(100.0, win_w - spec.SIDEBAR_WIDTH - 2.0 * spec.CONTENT_PADDING);
            const chart_w = @max(60.0, content_w - spec.GAP - spec.FILTERS_WIDTH);
            const card_x = spec.SIDEBAR_WIDTH + spec.CONTENT_PADDING;
            const filter_x = card_x + chart_w + spec.GAP;
            const track_x = card_x + chart_w - spec.CARD_PADDING - 196.0;
            for (0..spec.SEGMENTS.len) |s| {
                const sx = track_x + 2.0 + @as(f32, @floatFromInt(s)) * spec.SEGMENT_WIDTH;
                if (inRect(x, doc_y, sx, 234.0, spec.SEGMENT_WIDTH, spec.SEGMENT_HEIGHT)) {
                    if (self.segment != s) {
                        self.segment = s;
                        self.dirty_upper = true;
                        return true;
                    }
                    return changed;
                }
            }
            const fx = filter_x + 20.0;
            const fw = spec.FILTERS_WIDTH - 40.0;
            for (0..spec.Status.ALL.len) |k| {
                const cy = spec.CHECK_TOP + @as(f32, @floatFromInt(k)) * spec.CHECK_STRIDE;
                if (inRect(x, doc_y, fx, cy, fw, spec.CHECK_STRIDE)) {
                    self.shown[k] = !self.shown[k];
                    self.refreshVisible() catch {};
                    self.dirty_upper = true;
                    self.dirty_body = true;
                    self.scroll_dirty = true;
                    return true;
                }
            }
            const sw_x = filter_x + 276.0;
            if (inRect(x, doc_y, sw_x, spec.SWITCH_Y, spec.SWITCH_WIDTH, spec.SWITCH_HEIGHT)) {
                self.compare = !self.compare;
                self.dirty_upper = true;
                return true;
            }
            const rst_x = filter_x + 104.0;
            if (inRect(x, doc_y, rst_x, spec.BUTTONS_Y, spec.BUTTON_WIDTH, spec.CONTROL_HEIGHT)) {
                self.resetFilters();
                return true;
            }
            const col_end = content_w - 24.0;
            const sort_x = card_x + col_end - spec.SORT_WIDTH;
            const th = spec.TABLE_HEADER_HEIGHT;
            if (inRect(x, doc_y, sort_x, spec.TABLE_TOP, spec.SORT_WIDTH, th)) {
                self.sorted = !self.sorted;
                self.rebuildOrders();
                self.dirty_body = true;
                return true;
            }
        }
        return changed;
    }

    pub fn handleKey(self: *App, sym: u32, text: []const u8) bool {
        if (self.scenario != .app or !self.search_focused) return false;
        if (sym == XKB_KEY_BACKSPACE) {
            if (self.search_len == 0) return false;
            self.search_len -= 1;
            while (self.search_len > 0 and (self.search_buf[self.search_len] & 0xc0) == 0x80) {
                self.search_len -= 1;
            }
            self.dirty_chrome = true;
            self.search_box_dirty = true;
            if (spec.pageOf(self.active_nav) == .overview) {
                self.refreshVisible() catch {};
                self.dirty_upper = true;
                self.dirty_body = true;
                self.scroll_dirty = true;
            } else {
                self.orders_stale = true;
            }
            return true;
        }
        var added = false;
        for (text) |b| {
            if (b >= 0x20 and b != 0x7f and self.search_len < self.search_buf.len) {
                self.search_buf[self.search_len] = b;
                self.search_len += 1;
                added = true;
            }
        }
        if (added) {
            self.dirty_chrome = true;
            self.search_box_dirty = true;
            if (spec.pageOf(self.active_nav) == .overview) {
                self.refreshVisible() catch {};
                self.dirty_upper = true;
                self.dirty_body = true;
                self.scroll_dirty = true;
            } else {
                self.orders_stale = true;
            }
        }
        return added;
    }

    pub fn handleScroll(
        self: *App,
        dy: f32,
        lines: f32,
        wheel: bool,
        x: f32,
        y: f32,
        win_w: f32,
        win_h: f32,
    ) bool {
        const delta: f64 = if (dy != 0.0)
            @floatCast(dy)
        else if (wheel and lines != 0.0)
            @as(f64, lines) * 15.0
        else
            return false;
        if (self.scenario == .list) {
            if (y < spec.LIST_ROWS_TOP or y >= win_h or x < 0.0 or x >= win_w) return false;
            const vp_h: f64 = @max(1.0, @as(f64, win_h - spec.LIST_ROWS_TOP));
            const max_s = @max(0.0, self.content_height - vp_h);
            const next = std.math.clamp(self.scroll_y[0] + delta, 0.0, max_s);
            if (@abs(next - self.scroll_y[0]) < 0.001) return false;
            self.scroll_y[0] = next;
            return true;
        }
        if (x < spec.SIDEBAR_WIDTH or y < spec.TOPBAR_HEIGHT) return false;
        const vp_h: f64 = @max(1.0, @as(f64, win_h - spec.TOPBAR_HEIGHT));
        const max_s = @max(0.0, self.content_height - vp_h);
        const cur = self.scroll_y[self.active_nav];
        const next = std.math.clamp(cur + delta, 0.0, max_s);
        if (@abs(next - cur) < 0.001) return false;
        self.scroll_y[self.active_nav] = next;
        self.scroll_dirty = true;
        return true;
    }

    pub fn render(
        self: *App,
        atlas: *zui.Atlas,
        canvas: *zui.Canvas,
        text: *TextEngine,
        now_ns: u64,
        win_w: f32,
        win_h: f32,
    ) void {
        text.beginFrame();
        switch (self.scenario) {
            .app => self.renderApp(atlas, canvas, text, now_ns, win_w, win_h),
            .list => {
                const s = canvas.scene(0);
                s.begin();
                self.renderList(atlas, s, text, win_w, win_h);
                s.end();
            },
        }
    }

    fn renderList(
        self: *App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        win_w: f32,
        win_h: f32,
    ) void {
        const count = self.scenario.count();
        self.content_height = @as(f64, @floatFromInt(count)) * spec.ORDER_ROW_HEIGHT;
        const vp_h: f64 = @max(1.0, @as(f64, win_h - spec.LIST_ROWS_TOP));
        const max_s = @max(0.0, self.content_height - vp_h);
        if (self.scroll_y[0] > max_s) self.scroll_y[0] = max_s;
        const sy = self.scroll_y[0];
        const col_end = win_w - 24.0;

        s.push(0, .{ .clip = .{ .rect = .{
            .x = 0.0,
            .y = spec.LIST_ROWS_TOP,
            .w = win_w,
            .h = @max(0.0, win_h - spec.LIST_ROWS_TOP),
        } } });
        const top_idx: usize = @intFromFloat(@floor(sy / spec.ORDER_ROW_HEIGHT));
        const first: usize = @min(count, top_idx);
        const sub: f32 = @floatCast(sy - @as(f64, @floatFromInt(first)) * spec.ORDER_ROW_HEIGHT);
        const vis_rows: usize = @as(usize, @intFromFloat(@ceil(vp_h / spec.ORDER_ROW_HEIGHT))) + 2;
        const last = @min(count, first + vis_rows);
        for (first..last) |r| {
            const ord = spec.makeOrder(self.list_indices[r]);
            const dy = @as(f32, @floatFromInt(r - first)) * spec.ORDER_ROW_HEIGHT;
            const ry = spec.LIST_ROWS_TOP + dy - sub;
            const hovered = self.hover == .row and self.hover.row == r;
            drawOrderRow(atlas, s, text, &ord, 0.0, ry, win_w, col_end, hovered, false, true, true);
        }
        s.pop();

        drawOrderHeader(atlas, s, text, 0.0, 0.0, win_w, 0.0, col_end, self.sorted);
    }

    fn renderApp(
        self: *App,
        atlas: *zui.Atlas,
        canvas: *zui.Canvas,
        text: *TextEngine,
        now_ns: u64,
        win_w: f32,
        win_h: f32,
    ) void {
        if (win_w != self.last_w or win_h != self.last_h) {
            self.last_w = win_w;
            self.last_h = win_h;
            self.dirty_upper = true;
            self.dirty_body = true;
            self.dirty_chrome = true;
            self.dirty_overlay = true;
            self.scroll_dirty = true;
        }
        const page = spec.pageOf(self.active_nav);
        if (page == .overview and self.orders_stale) {
            self.refreshVisible() catch {};
            self.dirty_upper = true;
            self.dirty_body = true;
            self.orders_stale = false;
        }
        const content_x = spec.SIDEBAR_WIDTH;
        const content_y = spec.TOPBAR_HEIGHT;
        const content_vp_w = @max(0.0, win_w - content_x);
        const content_vp_h = @max(0.0, win_h - content_y);
        const content_w = @max(100.0, win_w - spec.SIDEBAR_WIDTH - 2.0 * spec.CONTENT_PADDING);
        const card_x = spec.SIDEBAR_WIDTH + spec.CONTENT_PADDING;
        const clip: zui.Clip = .{ .rect = .{
            .x = content_x,
            .y = content_y,
            .w = content_vp_w,
            .h = content_vp_h,
        } };
        const step = spec.LIVE_INTERVAL_MS * std.time.ns_per_ms;
        const live_tick: u64 = if (self.live_on) (now_ns -| self.live_start_ns) / step else 0;
        const rebuilt_upper = self.dirty_upper;
        const rebuilt_body = self.dirty_body;

        if (self.dirty_body) {
            const s1 = canvas.scene(1);
            s1.diff = false;
            s1.begin();
            s1.push(0, .{ .clip = clip });
            s1.push(SCROLL_TAG, .{});
            switch (page) {
                .overview => {
                    const table_h = self.drawOrdersBody(atlas, s1, text, card_x, content_w);
                    const base_h = spec.TABLE_TOP - spec.TOPBAR_HEIGHT;
                    self.content_height = base_h + table_h + spec.CONTENT_PADDING;
                },
                .messages => {
                    self.content_height = self.drawMessages(atlas, s1, text, card_x, content_w);
                },
                .empty => {
                    text.draw(
                        atlas,
                        s1,
                        .{
                            .x = content_x,
                            .y = spec.TOPBAR_HEIGHT + spec.EMPTY_TOP,
                            .w = content_vp_w,
                            .h = 20.0,
                        },
                        spec.EMPTY_LABEL,
                        spec.FONT_SIZE,
                        .regular,
                        .center,
                        spec.rgb(spec.MUTED),
                    );
                    self.content_height = content_vp_h;
                },
            }
            s1.pop();
            s1.pop();
            s1.end();
            canvas.damage(clip.rect);
        }

        const max_s = @max(0.0, self.content_height - @as(f64, @max(1.0, content_vp_h)));
        if (self.scroll_y[self.active_nav] > max_s) {
            self.scroll_y[self.active_nav] = max_s;
            self.scroll_dirty = true;
        }

        if (self.dirty_upper) {
            const s0 = canvas.scene(0);
            s0.begin();
            s0.push(0, .{ .clip = clip });
            s0.push(SCROLL_TAG, .{});
            if (page == .overview) {
                self.drawKpis(atlas, s0, text, card_x, content_w, live_tick);
                const chart_w = @max(60.0, content_w - spec.GAP - spec.FILTERS_WIDTH);
                const filter_x = card_x + chart_w + spec.GAP;
                self.drawChart(atlas, s0, text, card_x, chart_w);
                self.drawFilters(atlas, s0, text, filter_x);
                self.drawOrdersBack(s0, card_x, content_w);
            }
            s0.pop();
            s0.pop();
            s0.end();
        }

        const off: f32 = -@as(f32, @floatCast(self.scroll_y[self.active_nav]));
        const m: zui.Motion = .{
            .property = .translation,
            .from = .{ 0.0, off },
            .to = .{ 0.0, off },
            .duration_ms = 0.0,
            .curve = .{ .cubic = .{ 0.0, 0.0, 1.0, 1.0 } },
        };
        if (self.scroll_dirty or (rebuilt_upper and off != 0.0)) {
            canvas.scene(0).animate(SCROLL_TAG, m, now_ns) catch {};
        }
        if (self.scroll_dirty or (rebuilt_body and off != 0.0)) {
            canvas.scene(1).animate(SCROLL_TAG, m, now_ns) catch {};
        }

        if (self.dirty_chrome) {
            const s2 = canvas.scene(2);
            s2.begin();
            self.drawSidebar(atlas, s2, text, win_h);
            self.drawTopbar(atlas, s2, text, now_ns, win_w);
            s2.end();
        }
        if (self.dirty_overlay) {
            const s3 = canvas.scene(3);
            s3.begin();
            if (self.menu_open) self.drawExportMenu(atlas, s3, text, win_w);
            s3.end();
        }
        if (self.kpi_tick_dirty) {
            canvas.damage(.{ .x = content_x, .y = 0.0, .w = content_vp_w, .h = 204.0 });
            self.kpi_tick_dirty = false;
        }
        if (self.search_box_dirty) {
            const s_dx = win_w - spec.WINDOW_W;
            const s_rect: zui.Rect = .{
                .x = spec.SEARCH_X + s_dx,
                .y = 14.0,
                .w = spec.SEARCH_WIDTH,
                .h = spec.CONTROL_HEIGHT,
            };
            canvas.damage(s_rect);
            self.search_box_dirty = false;
        }
        self.dirty_upper = false;
        self.dirty_body = false;
        self.dirty_chrome = false;
        self.dirty_overlay = false;
        self.scroll_dirty = false;
    }

    fn drawSidebar(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        win_h: f32,
    ) void {
        s.item(0, .{ .box = .{
            .rect = .{ .x = 0.0, .y = 0.0, .w = spec.SIDEBAR_WIDTH, .h = win_h },
            .fill = .{ .color = spec.rgb(spec.SIDEBAR_BG) },
        } });
        s.item(0, .{ .box = .{
            .rect = .{ .x = 20.0, .y = 18.0, .w = spec.LOGO_SIZE, .h = spec.LOGO_SIZE },
            .radii = @splat(spec.LOGO_RADIUS),
            .fill = .{ .color = spec.rgb(spec.LOGO) },
        } });
        text.draw(
            atlas,
            s,
            .{ .x = 60.0, .y = 18.0, .w = 170.0, .h = spec.LOGO_SIZE },
            spec.APP_NAME,
            spec.TITLE_FONT,
            .semibold,
            .start,
            spec.rgb(spec.PRIMARY_TEXT),
        );
        for (spec.NAV_ITEMS, 0..) |label, i| {
            const ny = spec.NAV_TOP + @as(f32, @floatFromInt(i)) * spec.NAV_STRIDE;
            const active = self.active_nav == i;
            const hovered = self.hover == .nav and self.hover.nav == i;
            const bg = if (active)
                spec.rgb(spec.NAV_ACTIVE)
            else if (hovered)
                spec.rgb(spec.NAV_HOVER)
            else
                zui.Color{ 0.0, 0.0, 0.0, 0.0 };
            s.item(0, .{ .box = .{
                .rect = .{ .x = spec.NAV_X, .y = ny, .w = spec.NAV_WIDTH, .h = spec.NAV_HEIGHT },
                .radii = @splat(spec.NAV_RADIUS),
                .fill = .{ .color = bg },
            } });
            const ic = spec.rgb(if (active) spec.NAV_ICON_ACTIVE else spec.NAV_ICON_COLOR);
            s.item(0, .{ .box = .{
                .rect = .{
                    .x = spec.NAV_X + 16.0,
                    .y = ny + (spec.NAV_HEIGHT - spec.NAV_ICON) * 0.5,
                    .w = spec.NAV_ICON,
                    .h = spec.NAV_ICON,
                },
                .radii = @splat(4.0),
                .fill = .{ .color = ic },
            } });
            text.draw(
                atlas,
                s,
                .{ .x = spec.NAV_X + 44.0, .y = ny, .w = 140.0, .h = spec.NAV_HEIGHT },
                label,
                spec.FONT_SIZE,
                .regular,
                .start,
                spec.rgb(if (active) spec.PRIMARY_TEXT else spec.SIDEBAR_TEXT),
            );
            if (i == spec.BADGE_ITEM) {
                const badge_txt = "3";
                const bw = text.measure(atlas, badge_txt, 12.0, .semibold) + 14.0;
                const bx = spec.NAV_X + spec.NAV_WIDTH - 12.0 - bw;
                const by = ny + (spec.NAV_HEIGHT - 20.0) * 0.5;
                s.item(0, .{ .box = .{
                    .rect = .{ .x = bx, .y = by, .w = bw, .h = 20.0 },
                    .radii = @splat(10.0),
                    .fill = .{ .color = spec.rgb(spec.BADGE_BG) },
                } });
                text.draw(
                    atlas,
                    s,
                    .{ .x = bx, .y = by, .w = bw, .h = 20.0 },
                    badge_txt,
                    12.0,
                    .semibold,
                    .center,
                    spec.rgb(spec.PRIMARY_TEXT),
                );
            }
        }
        const user_rule_y = win_h - (spec.WINDOW_H - spec.USER_RULE_Y);
        s.item(0, .{ .box = .{
            .rect = .{ .x = 0.0, .y = user_rule_y, .w = spec.SIDEBAR_WIDTH, .h = 1.0 },
            .fill = .{ .color = spec.rgb(spec.SIDEBAR_RULE) },
        } });
        const av_y = user_rule_y + 20.0;
        drawAvatar(
            atlas,
            s,
            text,
            20.0,
            av_y,
            spec.USER_AVATAR,
            spec.USER_COLOR,
            spec.USER_INITIALS,
            12.0,
        );
        text.draw(
            atlas,
            s,
            .{ .x = 64.0, .y = av_y - 1.0, .w = 160.0, .h = 18.0 },
            spec.USER_NAME,
            spec.FONT_SIZE,
            .regular,
            .start,
            spec.rgb(spec.PRIMARY_TEXT),
        );
        text.draw(
            atlas,
            s,
            .{ .x = 64.0, .y = av_y + 17.0, .w = 160.0, .h = 16.0 },
            spec.USER_ROLE,
            12.0,
            .regular,
            .start,
            spec.rgb(spec.SIDEBAR_MUTED),
        );
    }

    fn drawTopbar(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        now_ns: u64,
        win_w: f32,
    ) void {
        const bar_w = @max(0.0, win_w - spec.SIDEBAR_WIDTH);
        s.push(0, .{ .clip = .{ .rect = .{
            .x = spec.SIDEBAR_WIDTH,
            .y = 0.0,
            .w = bar_w,
            .h = spec.TOPBAR_HEIGHT,
        } } });
        const bar_h = spec.TOPBAR_HEIGHT - 1.0;
        s.item(0, .{ .box = .{
            .rect = boxRect(spec.SIDEBAR_WIDTH, 0.0, bar_w, bar_h),
            .fill = .{ .color = spec.rgb(spec.TOPBAR_BG) },
        } });
        s.item(0, .{ .box = .{
            .rect = boxRect(spec.SIDEBAR_WIDTH, bar_h, bar_w, 1.0),
            .fill = .{ .color = spec.rgb(spec.RULE) },
        } });
        text.draw(
            atlas,
            s,
            .{ .x = spec.TOPBAR_TITLE_X, .y = 0.0, .w = 240.0, .h = spec.TOPBAR_HEIGHT },
            spec.NAV_ITEMS[self.active_nav],
            spec.TITLE_FONT + 4.0,
            .semibold,
            .start,
            spec.rgb(spec.TEXT),
        );
        const dx = win_w - spec.WINDOW_W;
        const sx = spec.SEARCH_X + dx;
        const border_col = if (self.search_focused) spec.PRIMARY else spec.INPUT_BORDER;
        s.item(0, .{ .box = .{
            .rect = .{ .x = sx, .y = 14.0, .w = spec.SEARCH_WIDTH, .h = spec.CONTROL_HEIGHT },
            .radii = @splat(8.0),
            .fill = .{ .color = spec.rgb(spec.INPUT_BG) },
            .edge = .{ .color = spec.rgb(border_col), .width = 1.0 },
        } });
        const q = self.searchText();
        const show_txt = if (q.len > 0) q else spec.SEARCH_PLACEHOLDER;
        const txt_col = if (q.len > 0) spec.TEXT else spec.MUTED;
        text.draw(
            atlas,
            s,
            .{ .x = sx + 12.0, .y = 14.0, .w = spec.SEARCH_WIDTH - 24.0, .h = spec.CONTROL_HEIGHT },
            show_txt,
            spec.FONT_SIZE,
            .regular,
            .start,
            spec.rgb(txt_col),
        );
        if (self.search_focused) {
            const tw = if (q.len > 0) text.measure(atlas, q, spec.FONT_SIZE, .regular) else 0.0;
            s.item(0, .{ .box = .{
                .rect = .{ .x = sx + 12.0 + tw + 1.0, .y = 23.0, .w = 1.5, .h = 18.0 },
                .fill = .{ .color = spec.rgb(spec.PRIMARY) },
            } });
        }
        drawSwitch(s, spec.LIVE_X + dx, spec.LIVE_Y, self.live_on);
        if (self.live_on) {
            const elapsed_ns = now_ns -| self.live_start_ns;
            const period_ns = spec.SPINNER_PERIOD_MS * std.time.ns_per_ms;
            const frac: f32 = @as(f32, @floatFromInt(elapsed_ns % period_ns)) /
                @as(f32, @floatFromInt(period_ns));
            const angle = frac * std.math.tau;
            const cs = @cos(angle);
            const sn = @sin(angle);
            const cx = spec.SPINNER_X + dx + spec.SPINNER_SIZE * 0.5;
            const cy = spec.TOPBAR_HEIGHT * 0.5;
            const half = spec.SPINNER_SIZE * 0.5;
            s.push(0, .{ .transform = .{ cs, sn, -sn, cs, cx, cy } });
            s.item(0, .{ .box = .{
                .rect = .{ .x = -half, .y = -half, .w = spec.SPINNER_SIZE, .h = spec.SPINNER_SIZE },
                .radii = @splat(spec.SPINNER_RADIUS),
                .fill = .{ .color = spec.rgb(spec.PRIMARY) },
            } });
            s.pop();
        }
        drawPrimaryButton(
            atlas,
            s,
            text,
            spec.EXPORT_X + dx,
            14.0,
            spec.EXPORT_WIDTH,
            spec.CONTROL_HEIGHT,
            spec.EXPORT_LABEL,
        );
        drawAvatar(
            atlas,
            s,
            text,
            spec.TOPBAR_AVATAR_X + dx,
            14.0,
            spec.CONTROL_HEIGHT,
            spec.USER_COLOR,
            spec.USER_INITIALS,
            13.0,
        );
        s.pop();
    }

    fn drawExportMenu(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        win_w: f32,
    ) void {
        const dx = win_w - spec.WINDOW_W;
        const mx = spec.MENU_X + dx;
        const menu_n: f32 = @floatFromInt(spec.MENU_ITEMS.len);
        const mh = 2.0 * spec.MENU_PADDING + menu_n * spec.MENU_ITEM_HEIGHT;
        const rect = boxRect(mx, spec.MENU_Y, spec.MENU_WIDTH, mh);
        const r8: [4]f32 = @splat(8.0);
        s.item(0, .{ .shadow = .{ .rect = rect, .radii = r8, .shadow = spec.SHADOW_CARD } });
        s.item(0, .{ .box = .{
            .rect = rect,
            .radii = r8,
            .fill = .{ .color = spec.rgb(spec.CARD_BG) },
            .edge = .{ .color = spec.rgb(spec.RULE), .width = 1.0 },
        } });
        const my0 = spec.MENU_Y + spec.MENU_PADDING;
        for (spec.MENU_ITEMS, 0..) |label, m| {
            const iy = my0 + @as(f32, @floatFromInt(m)) * spec.MENU_ITEM_HEIGHT;
            const hovered = self.hover == .menu and self.hover.menu == m;
            const bg = if (hovered) spec.rgb(spec.MENU_HOVER) else zui.Color{ 0.0, 0.0, 0.0, 0.0 };
            s.item(0, .{ .box = .{
                .rect = .{
                    .x = mx + spec.MENU_PADDING,
                    .y = iy,
                    .w = spec.MENU_WIDTH - 2.0 * spec.MENU_PADDING,
                    .h = spec.MENU_ITEM_HEIGHT,
                },
                .radii = @splat(6.0),
                .fill = .{ .color = bg },
            } });
            text.draw(
                atlas,
                s,
                .{
                    .x = mx + spec.MENU_PADDING + 12.0,
                    .y = iy,
                    .w = spec.MENU_WIDTH - 2.0 * spec.MENU_PADDING - 24.0,
                    .h = spec.MENU_ITEM_HEIGHT,
                },
                label,
                spec.FONT_SIZE,
                .regular,
                .start,
                spec.rgb(spec.TEXT),
            );
        }
    }

    fn drawKpis(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        card_x: f32,
        content_w: f32,
        tick: u64,
    ) void {
        _ = self;
        const count_f: f32 = @floatFromInt(spec.KPI_COUNT);
        const kpi_w = (content_w - (count_f - 1.0) * spec.GAP) / count_f;
        const cy = spec.TOPBAR_HEIGHT + spec.CONTENT_PADDING;
        var vbuf: [32]u8 = undefined;
        for (spec.KPIS, 0..) |kpi, k| {
            const cx = card_x + @as(f32, @floatFromInt(k)) * (kpi_w + spec.GAP);
            const rect: zui.Rect = .{ .x = cx, .y = cy, .w = kpi_w, .h = spec.KPI_HEIGHT };
            s.item(0, .{ .shadow = .{
                .rect = rect,
                .radii = @splat(spec.CARD_RADIUS),
                .shadow = spec.SHADOW_CARD,
            } });
            s.item(0, .{ .box = .{
                .rect = rect,
                .radii = @splat(spec.CARD_RADIUS),
                .fill = .{ .color = spec.rgb(spec.CARD_BG) },
            } });
            s.push(0, .{ .clip = .{ .rect = rect, .radius = spec.CARD_RADIUS } });
            text.draw(
                atlas,
                s,
                .{ .x = cx + 20.0, .y = cy + 18.0, .w = kpi_w - 40.0, .h = 18.0 },
                kpi.label,
                13.0,
                .regular,
                .start,
                spec.rgb(spec.MUTED),
            );
            const val_txt = spec.kpiValue(&vbuf, k, tick);
            text.draw(
                atlas,
                s,
                .{ .x = cx + 20.0, .y = cy + 40.0, .w = kpi_w - 40.0, .h = 30.0 },
                val_txt,
                24.0,
                .bold,
                .start,
                spec.rgb(spec.TEXT),
            );
            const bg_c = if (kpi.up) spec.UP_BG else spec.DOWN_BG;
            const fg_c = if (kpi.up) spec.UP_TEXT else spec.DOWN_TEXT;
            drawPill(atlas, s, text, cx + 20.0, cy + 78.0, kpi.delta, bg_c, fg_c, 22.0, 8.0);
            const spark_total_w = spec.SPARK_STEP * @as(f32, @floatFromInt(spec.SPARK_BARS - 1)) +
                spec.SPARK_BAR_WIDTH;
            const spark_x0 = cx + kpi_w - 20.0 - spark_total_w;
            for (kpi.spark, 0..) |bh, i| {
                const bx = spark_x0 + @as(f32, @floatFromInt(i)) * spec.SPARK_STEP;
                s.item(0, .{ .box = .{
                    .rect = .{ .x = bx, .y = cy + 92.0 - bh, .w = spec.SPARK_BAR_WIDTH, .h = bh },
                    .radii = @splat(2.0),
                    .fill = .{ .color = spec.rgb(spec.SPARK) },
                } });
            }
            s.pop();
        }
    }

    fn drawChart(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        card_x: f32,
        chart_w: f32,
    ) void {
        const card_y = spec.TOPBAR_HEIGHT + spec.CONTENT_PADDING + spec.KPI_HEIGHT + spec.GAP;
        const rect: zui.Rect = .{ .x = card_x, .y = card_y, .w = chart_w, .h = spec.ROW2_HEIGHT };
        s.item(0, .{ .shadow = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .shadow = spec.SHADOW_CARD,
        } });
        s.item(0, .{ .box = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .fill = .{ .color = spec.rgb(spec.CARD_BG) },
        } });
        s.push(0, .{ .clip = .{ .rect = rect, .radius = spec.CARD_RADIUS } });
        text.draw(
            atlas,
            s,
            .{ .x = card_x + 20.0, .y = card_y + 20.0, .w = 160.0, .h = 22.0 },
            spec.CHART_TITLE,
            spec.TITLE_FONT,
            .semibold,
            .start,
            spec.rgb(spec.TEXT),
        );
        const track_w = @as(f32, @floatFromInt(spec.SEGMENTS.len)) * spec.SEGMENT_WIDTH + 4.0;
        const track_x = card_x + chart_w - spec.CARD_PADDING - track_w;
        const track_y = card_y + 16.0;
        s.item(0, .{ .box = .{
            .rect = .{ .x = track_x, .y = track_y, .w = track_w, .h = spec.SEGMENT_HEIGHT + 4.0 },
            .radii = @splat(8.0),
            .fill = .{ .color = spec.rgb(spec.SEGMENT_TRACK) },
        } });
        for (spec.SEGMENTS, 0..) |seg_label, i| {
            const sx = track_x + 2.0 + @as(f32, @floatFromInt(i)) * spec.SEGMENT_WIDTH;
            const sy = track_y + 2.0;
            const selected = self.segment == i;
            if (selected) {
                const sr = boxRect(sx, sy, spec.SEGMENT_WIDTH, spec.SEGMENT_HEIGHT);
                const r6: [4]f32 = @splat(6.0);
                const sh = spec.SHADOW_SMALL;
                s.item(0, .{ .shadow = .{ .rect = sr, .radii = r6, .shadow = sh } });
                s.item(0, .{ .box = .{
                    .rect = sr,
                    .radii = r6,
                    .fill = .{ .color = spec.rgb(spec.CARD_BG) },
                } });
            }
            text.draw(
                atlas,
                s,
                .{ .x = sx, .y = sy, .w = spec.SEGMENT_WIDTH, .h = spec.SEGMENT_HEIGHT },
                seg_label,
                13.0,
                .semibold,
                .center,
                spec.rgb(if (selected) spec.TEXT else spec.MUTED),
            );
        }
        const plot_w = @max(0.0, chart_w - 2.0 * spec.CARD_PADDING);
        for (spec.GRID_LINES) |gy| {
            s.item(0, .{ .box = .{
                .rect = .{ .x = spec.PLOT_X, .y = gy, .w = plot_w, .h = 1.0 },
                .fill = .{ .color = spec.rgb(spec.GRID) },
            } });
        }
        const bar_radii = [4]f32{ 4.0, 4.0, 0.0, 0.0 };
        const pb = spec.PLOT_BOTTOM;
        for (0..spec.CHART_BARS) |i| {
            const slot_x = spec.PLOT_X + @as(f32, @floatFromInt(i)) * spec.CHART_SLOT;
            const cur_h = spec.barHeight(self.segment, i);
            if (self.compare) {
                const prev_h = spec.previousHeight(self.segment, i);
                s.item(0, .{ .box = .{
                    .rect = boxRect(slot_x + 3.0, pb - prev_h, 8.0, prev_h),
                    .radii = bar_radii,
                    .fill = .{ .color = spec.rgb(spec.BAR_PREVIOUS) },
                } });
                s.item(0, .{ .box = .{
                    .rect = boxRect(slot_x + 13.0, pb - cur_h, 8.0, cur_h),
                    .radii = bar_radii,
                    .fill = .{ .color = spec.rgb(spec.BAR) },
                } });
            } else {
                s.item(0, .{ .box = .{
                    .rect = boxRect(slot_x + 4.0, pb - cur_h, 17.0, cur_h),
                    .radii = bar_radii,
                    .fill = .{ .color = spec.rgb(spec.BAR) },
                } });
            }
        }
        s.pop();
    }

    fn drawFilters(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        filter_x: f32,
    ) void {
        const card_y = spec.TOPBAR_HEIGHT + spec.CONTENT_PADDING + spec.KPI_HEIGHT + spec.GAP;
        const rect = boxRect(filter_x, card_y, spec.FILTERS_WIDTH, spec.ROW2_HEIGHT);
        s.item(0, .{ .shadow = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .shadow = spec.SHADOW_CARD,
        } });
        s.item(0, .{ .box = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .fill = .{ .color = spec.rgb(spec.CARD_BG) },
        } });
        s.push(0, .{ .clip = .{ .rect = rect, .radius = spec.CARD_RADIUS } });
        text.draw(
            atlas,
            s,
            .{ .x = filter_x + 20.0, .y = card_y + 20.0, .w = 200.0, .h = 22.0 },
            spec.FILTERS_TITLE,
            spec.TITLE_FONT,
            .semibold,
            .start,
            spec.rgb(spec.TEXT),
        );
        for (spec.Status.ALL, 0..) |st, k| {
            const ry = spec.CHECK_TOP + @as(f32, @floatFromInt(k)) * spec.CHECK_STRIDE;
            const bx = filter_x + 20.0;
            const by = ry + (spec.CHECK_STRIDE - spec.CHECK_SIZE) * 0.5;
            const checked = self.shown[k];
            const edge_c = spec.rgb(spec.INPUT_BORDER);
            const edge: ?zui.Edge = if (checked) null else .{ .color = edge_c, .width = 1.0 };
            s.item(0, .{ .box = .{
                .rect = .{ .x = bx, .y = by, .w = spec.CHECK_SIZE, .h = spec.CHECK_SIZE },
                .radii = @splat(4.0),
                .fill = .{ .color = spec.rgb(if (checked) spec.PRIMARY else spec.CARD_BG) },
                .edge = edge,
            } });
            if (checked) {
                const cmds = [_]zui.Command{
                    .{ .move = .{ bx + 4.0, by + 9.5 } },
                    .{ .line = .{ bx + 7.5, by + 13.0 } },
                    .{ .line = .{ bx + 14.0, by + 5.5 } },
                };
                s.item(0, .{ .path = .{
                    .commands = &cmds,
                    .stroke = .{
                        .width = 2.0,
                        .color = spec.rgb(spec.PRIMARY_TEXT),
                        .join = .round,
                        .cap = .round,
                    },
                } });
            }
            text.draw(
                atlas,
                s,
                .{ .x = filter_x + 48.0, .y = ry, .w = 240.0, .h = spec.CHECK_STRIDE },
                st.label(),
                spec.FONT_SIZE,
                .regular,
                .start,
                spec.rgb(spec.TEXT),
            );
        }
        text.draw(
            atlas,
            s,
            .{ .x = filter_x + 20.0, .y = spec.COMPARE_Y, .w = 240.0, .h = 28.0 },
            spec.COMPARE_LABEL,
            spec.FONT_SIZE,
            .regular,
            .start,
            spec.rgb(spec.TEXT),
        );
        drawSwitch(s, filter_x + 276.0, spec.SWITCH_Y, self.compare);
        drawSecondaryButton(
            atlas,
            s,
            text,
            filter_x + 104.0,
            spec.BUTTONS_Y,
            spec.BUTTON_WIDTH,
            spec.CONTROL_HEIGHT,
            spec.RESET_LABEL,
        );
        drawPrimaryButton(
            atlas,
            s,
            text,
            filter_x + 216.0,
            spec.BUTTONS_Y,
            spec.BUTTON_WIDTH,
            spec.CONTROL_HEIGHT,
            spec.APPLY_LABEL,
        );
        s.pop();
    }

    fn drawOrdersBack(self: *const App, s: *zui.Scene, card_x: f32, content_w: f32) void {
        const vis = self.visible_indices.items;
        const rows_h = @as(f32, @floatFromInt(vis.len)) * spec.ORDER_ROW_HEIGHT;
        const card_h = spec.TABLE_HEADER_HEIGHT + rows_h;
        const rect: zui.Rect = .{ .x = card_x, .y = spec.TABLE_TOP, .w = content_w, .h = card_h };
        s.item(0, .{ .shadow = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .shadow = spec.SHADOW_CARD,
        } });
        s.item(0, .{ .box = .{
            .rect = rect,
            .radii = @splat(spec.CARD_RADIUS),
            .fill = .{ .color = spec.rgb(spec.CARD_BG) },
        } });
        const rows_top = spec.TABLE_TOP + spec.TABLE_HEADER_HEIGHT;
        if (self.hover == .row and self.hover.row < vis.len) {
            const r = self.hover.row;
            const is_last = r + 1 == vis.len;
            const ry = rows_top + @as(f32, @floatFromInt(r)) * spec.ORDER_ROW_HEIGHT;
            const rh = if (is_last) spec.ORDER_ROW_HEIGHT else spec.ORDER_ROW_HEIGHT - 1.0;
            const br: f32 = if (is_last) spec.CARD_RADIUS else 0.0;
            s.item(0, .{ .box = .{
                .rect = .{ .x = card_x, .y = ry, .w = content_w, .h = rh },
                .radii = .{ 0.0, 0.0, br, br },
                .fill = .{ .color = spec.rgb(spec.ROW_HOVER) },
            } });
        } else {
            s.item(0, .{ .box = .{
                .rect = .{ .x = card_x, .y = rows_top, .w = content_w, .h = 1.0 },
                .fill = .{ .color = .{ 1.0, 1.0, 1.0, 0.0 } },
            } });
        }
    }

    fn drawOrdersBody(
        self: *const App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        card_x: f32,
        content_w: f32,
    ) f32 {
        const vis = self.visible_indices.items;
        const rows_h = @as(f32, @floatFromInt(vis.len)) * spec.ORDER_ROW_HEIGHT;
        const card_h = spec.TABLE_HEADER_HEIGHT + rows_h;
        const col_end = content_w - 24.0;
        drawOrderHeader(
            atlas,
            s,
            text,
            card_x,
            spec.TABLE_TOP,
            content_w,
            spec.CARD_RADIUS,
            col_end,
            self.sorted,
        );
        const rows_top = spec.TABLE_TOP + spec.TABLE_HEADER_HEIGHT;
        const h = spec.ORDER_ROW_HEIGHT - 1.0;
        var pill_w: [4]f32 = undefined;
        var status_bg: [4]zui.Color = undefined;
        var colors: [7]zui.Color = undefined;
        colors[0] = spec.rgb(spec.TEXT);
        colors[1] = spec.rgb(spec.MUTED);
        colors[2] = spec.rgb(spec.PRIMARY_TEXT);
        inline for (0..4) |k| {
            const st: spec.Status = @enumFromInt(k);
            const sc = st.colors();
            pill_w[k] = text.measure(atlas, st.label(), 12.0, .semibold) + 20.0;
            status_bg[k] = spec.rgb(sc.bg);
            colors[3 + k] = spec.rgb(sc.fg);
        }
        const track_col = spec.rgb(spec.TRACK);
        const prim_col = spec.rgb(spec.PRIMARY);
        const rule_col = spec.rgb(spec.ROW_RULE);
        var r0: usize = 0;
        while (r0 < vis.len) : (r0 += 16) {
            const r1 = @min(r0 + 16, vis.len);
            text.beginGroup(&colors);
            for (r0..r1) |r| {
                const ord = &self.orders[vis[r]];
                const ry = rows_top + @as(f32, @floatFromInt(r)) * spec.ORDER_ROW_HEIGHT;
                const is_last = r + 1 == vis.len;
                const av_y = ry + (h - spec.AVATAR) * 0.5;
                const av_r = boxRect(card_x + spec.COL_CUSTOMER, av_y, spec.AVATAR, spec.AVATAR);
                s.item(0, .{ .box = .{
                    .rect = av_r,
                    .radii = @splat(spec.AVATAR * 0.5),
                    .fill = .{ .color = spec.rgb(ord.avatar) },
                } });
                const si: usize = @intFromEnum(ord.status);
                const pw = pill_w[si];
                const pill_y = ry + (h - 22.0) * 0.5;
                s.item(0, .{ .box = .{
                    .rect = .{ .x = card_x + spec.COL_STATUS, .y = pill_y, .w = pw, .h = 22.0 },
                    .radii = @splat(11.0),
                    .fill = .{ .color = status_bg[si] },
                } });
                const py = ry + (h - spec.PROGRESS_HEIGHT) * 0.5;
                s.item(0, .{ .box = .{
                    .rect = .{
                        .x = card_x + spec.COL_PROGRESS,
                        .y = py,
                        .w = spec.PROGRESS_WIDTH,
                        .h = spec.PROGRESS_HEIGHT,
                    },
                    .radii = @splat(spec.PROGRESS_HEIGHT * 0.5),
                    .fill = .{ .color = track_col },
                } });
                const pct: f32 = @as(f32, @floatFromInt(ord.progress)) / 100.0;
                const fill_w = spec.PROGRESS_WIDTH * pct;
                s.item(0, .{ .box = .{
                    .rect = .{
                        .x = card_x + spec.COL_PROGRESS,
                        .y = py,
                        .w = if (ord.progress > 0) fill_w else 1.0,
                        .h = spec.PROGRESS_HEIGHT,
                    },
                    .radii = @splat(spec.PROGRESS_HEIGHT * 0.5),
                    .fill = .{ .color = if (ord.progress > 0) prim_col else CLEAR },
                } });
                if (!is_last) {
                    s.item(0, .{ .box = .{
                        .rect = .{ .x = card_x, .y = ry + h, .w = content_w, .h = 1.0 },
                        .fill = .{ .color = rule_col },
                    } });
                }
                _ = text.drawSlot(
                    1,
                    atlas,
                    s,
                    .{ .x = card_x + spec.COL_ORDER, .y = ry, .w = 100.0, .h = h },
                    ord.numberText(),
                    spec.FONT_SIZE,
                    .regular,
                    .start,
                );
                _ = text.drawSlot(
                    2,
                    atlas,
                    s,
                    av_r,
                    ord.initialsText(),
                    11.0,
                    .semibold,
                    .center,
                );
                _ = text.drawSlot(
                    0,
                    atlas,
                    s,
                    .{ .x = card_x + spec.COL_CUSTOMER + 40.0, .y = ry, .w = 240.0, .h = h },
                    ord.customerText(),
                    spec.FONT_SIZE,
                    .regular,
                    .start,
                );
                _ = text.drawSlot(
                    3 + si,
                    atlas,
                    s,
                    .{ .x = card_x + spec.COL_STATUS, .y = pill_y, .w = pw, .h = 22.0 },
                    ord.status.label(),
                    12.0,
                    .semibold,
                    .center,
                );
                _ = text.drawSlot(
                    0,
                    atlas,
                    s,
                    .{ .x = card_x + col_end - 160.0, .y = ry, .w = 160.0, .h = h },
                    ord.amountText(),
                    spec.FONT_SIZE,
                    .semibold,
                    .end,
                );
            }
            text.endGroup(s);
        }
        return card_h;
    }

    fn drawMessages(
        self: *App,
        atlas: *zui.Atlas,
        s: *zui.Scene,
        text: *TextEngine,
        card_x: f32,
        content_w: f32,
    ) f64 {
        const body_max_w = @max(40.0, content_w - spec.MESSAGE_TEXT_X - spec.MESSAGE_PAD_X);
        var y: f32 = spec.TOPBAR_HEIGHT + spec.CONTENT_PADDING;
        const card_bg = spec.rgb(spec.CARD_BG);
        const colors = [_]zui.Color{
            spec.rgb(spec.TEXT),
            spec.rgb(spec.MUTED),
            spec.rgb(spec.PRIMARY_TEXT),
        };
        var m0: usize = 0;
        while (m0 < self.messages.len) : (m0 += 8) {
            const m1 = @min(m0 + 8, self.messages.len);
            text.beginGroup(&colors);
            for (m0..m1) |i| {
                const msg = &self.messages[i];
                if (i > 0) y += spec.MESSAGE_GAP;
                const body = msg.bodyText();
                const fs = spec.FONT_SIZE;
                const spans = text.wrapSpans(atlas, body, body_max_w, fs, .regular);
                const text_h = spec.MESSAGE_LINE * @as(f32, @floatFromInt(1 + spans.len));
                const inner_h = @max(spec.MESSAGE_AVATAR, text_h);
                const card_h = inner_h + 2.0 * spec.MESSAGE_PAD_Y;
                const rect: zui.Rect = .{ .x = card_x, .y = y, .w = content_w, .h = card_h };
                s.item(0, .{ .shadow = .{
                    .rect = rect,
                    .radii = @splat(spec.CARD_RADIUS),
                    .shadow = spec.SHADOW_CARD,
                } });
                s.item(0, .{ .box = .{
                    .rect = rect,
                    .radii = @splat(spec.CARD_RADIUS),
                    .fill = .{ .color = card_bg },
                } });
                const av_x = card_x + spec.MESSAGE_PAD_X;
                const av_y = y + spec.MESSAGE_PAD_Y;
                const av_sz = spec.MESSAGE_AVATAR;
                const av_r = boxRect(av_x, av_y, av_sz, av_sz);
                s.item(0, .{ .box = .{
                    .rect = av_r,
                    .radii = @splat(av_sz * 0.5),
                    .fill = .{ .color = spec.rgb(msg.avatar) },
                } });
                _ = text.drawSlot(
                    2,
                    atlas,
                    s,
                    av_r,
                    msg.initialsText(),
                    13.0,
                    .semibold,
                    .center,
                );
                const tx = card_x + spec.MESSAGE_TEXT_X;
                const ty = y + spec.MESSAGE_PAD_Y;
                const author_w = text.drawSlot(
                    0,
                    atlas,
                    s,
                    .{ .x = tx, .y = ty, .w = body_max_w, .h = spec.MESSAGE_LINE },
                    msg.authorText(),
                    spec.FONT_SIZE,
                    .semibold,
                    .start,
                );
                for (spans, 0..) |sp, li| {
                    const ly = ty + spec.MESSAGE_LINE * @as(f32, @floatFromInt(1 + li));
                    _ = text.drawSlot(
                        0,
                        atlas,
                        s,
                        .{ .x = tx, .y = ly, .w = body_max_w, .h = spec.MESSAGE_LINE },
                        body[sp.start..sp.end],
                        spec.FONT_SIZE,
                        .regular,
                        .start,
                    );
                }
                _ = text.drawSlot(
                    1,
                    atlas,
                    s,
                    .{ .x = tx + author_w + 8.0, .y = ty, .w = 80.0, .h = spec.MESSAGE_LINE },
                    msg.timeText(),
                    13.0,
                    .regular,
                    .start,
                );
                y += card_h;
            }
            text.endGroup(s);
        }
        return @as(f64, y - spec.TOPBAR_HEIGHT + spec.CONTENT_PADDING);
    }
};

fn drawOrderHeader(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    x: f32,
    y: f32,
    w: f32,
    radius: f32,
    col_amount_end: f32,
    sorted: bool,
) void {
    const h = spec.TABLE_HEADER_HEIGHT - 1.0;
    s.item(0, .{ .box = .{
        .rect = .{ .x = x, .y = y, .w = w, .h = h },
        .radii = .{ radius, radius, 0.0, 0.0 },
        .fill = .{ .color = spec.rgb(spec.TABLE_HEADER_BG) },
    } });
    s.item(0, .{ .box = .{
        .rect = .{ .x = x, .y = y + h, .w = w, .h = 1.0 },
        .fill = .{ .color = spec.rgb(spec.RULE) },
    } });
    const cols = [_]f32{ spec.COL_ORDER, spec.COL_CUSTOMER, spec.COL_STATUS, spec.COL_PROGRESS };
    for (cols, 0..) |cx, i| {
        text.draw(
            atlas,
            s,
            .{ .x = x + cx, .y = y, .w = 140.0, .h = h },
            spec.COLUMNS[i],
            12.0,
            .semibold,
            .start,
            spec.rgb(spec.MUTED),
        );
    }
    text.draw(
        atlas,
        s,
        .{ .x = x + col_amount_end - spec.SORT_WIDTH, .y = y, .w = spec.SORT_WIDTH, .h = h },
        spec.COLUMNS[spec.SORT_COLUMN],
        12.0,
        .semibold,
        .end,
        spec.rgb(if (sorted) spec.PRIMARY else spec.MUTED),
    );
}

fn drawOrderRow(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    ord: *const spec.Order,
    x: f32,
    y: f32,
    w: f32,
    col_amount_end: f32,
    hovered: bool,
    is_last: bool,
    always_rule: bool,
    draw_bg: bool,
) void {
    const h = spec.ORDER_ROW_HEIGHT - 1.0;
    const br: f32 = if (is_last) spec.CARD_RADIUS else 0.0;
    if (draw_bg) {
        const bg = if (hovered) spec.rgb(spec.ROW_HOVER) else zui.Color{ 1.0, 1.0, 1.0, 0.0 };
        const rh = if (is_last and !always_rule) spec.ORDER_ROW_HEIGHT else h;
        s.item(0, .{ .box = .{
            .rect = .{ .x = x, .y = y, .w = w, .h = rh },
            .radii = .{ 0.0, 0.0, br, br },
            .fill = .{ .color = bg },
        } });
    }
    text.draw(
        atlas,
        s,
        .{ .x = x + spec.COL_ORDER, .y = y, .w = 100.0, .h = h },
        ord.numberText(),
        spec.FONT_SIZE,
        .regular,
        .start,
        spec.rgb(spec.MUTED),
    );
    drawAvatar(
        atlas,
        s,
        text,
        x + spec.COL_CUSTOMER,
        y + (h - spec.AVATAR) * 0.5,
        spec.AVATAR,
        ord.avatar,
        ord.initialsText(),
        11.0,
    );
    const sc = ord.status.colors();
    drawPill(
        atlas,
        s,
        text,
        x + spec.COL_STATUS,
        y + (h - 22.0) * 0.5,
        ord.status.label(),
        sc.bg,
        sc.fg,
        22.0,
        10.0,
    );
    const py = y + (h - spec.PROGRESS_HEIGHT) * 0.5;
    s.item(0, .{ .box = .{
        .rect = .{
            .x = x + spec.COL_PROGRESS,
            .y = py,
            .w = spec.PROGRESS_WIDTH,
            .h = spec.PROGRESS_HEIGHT,
        },
        .radii = @splat(spec.PROGRESS_HEIGHT * 0.5),
        .fill = .{ .color = spec.rgb(spec.TRACK) },
    } });
    const fill_w = spec.PROGRESS_WIDTH * (@as(f32, @floatFromInt(ord.progress)) / 100.0);
    const fill_c = if (ord.progress > 0) spec.rgb(spec.PRIMARY) else CLEAR;
    s.item(0, .{ .box = .{
        .rect = .{
            .x = x + spec.COL_PROGRESS,
            .y = py,
            .w = if (ord.progress > 0) fill_w else 1.0,
            .h = spec.PROGRESS_HEIGHT,
        },
        .radii = @splat(spec.PROGRESS_HEIGHT * 0.5),
        .fill = .{ .color = fill_c },
    } });
    text.beginColor(spec.rgb(spec.TEXT));
    text.draw(
        atlas,
        s,
        .{ .x = x + spec.COL_CUSTOMER + 40.0, .y = y, .w = 240.0, .h = h },
        ord.customerText(),
        spec.FONT_SIZE,
        .regular,
        .start,
        spec.rgb(spec.TEXT),
    );
    text.draw(
        atlas,
        s,
        .{ .x = x + col_amount_end - 160.0, .y = y, .w = 160.0, .h = h },
        ord.amountText(),
        spec.FONT_SIZE,
        .semibold,
        .end,
        spec.rgb(spec.TEXT),
    );
    text.endColor(s);
    if (always_rule or !is_last) {
        s.item(0, .{ .box = .{
            .rect = .{ .x = x, .y = y + h, .w = w, .h = 1.0 },
            .fill = .{ .color = spec.rgb(spec.ROW_RULE) },
        } });
    }
}

fn drawAvatar(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    x: f32,
    y: f32,
    size: f32,
    fill: u32,
    initials: []const u8,
    font_size: f32,
) void {
    s.item(0, .{ .box = .{
        .rect = .{ .x = x, .y = y, .w = size, .h = size },
        .radii = @splat(size * 0.5),
        .fill = .{ .color = spec.rgb(fill) },
    } });
    text.draw(
        atlas,
        s,
        .{ .x = x, .y = y, .w = size, .h = size },
        initials,
        font_size,
        .semibold,
        .center,
        spec.rgb(spec.PRIMARY_TEXT),
    );
}

fn drawPill(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    x: f32,
    y: f32,
    label: []const u8,
    bg: u32,
    fg: u32,
    h: f32,
    pad_x: f32,
) void {
    const tw = text.measure(atlas, label, 12.0, .semibold);
    const pw = tw + 2.0 * pad_x;
    s.item(0, .{ .box = .{
        .rect = .{ .x = x, .y = y, .w = pw, .h = h },
        .radii = @splat(h * 0.5),
        .fill = .{ .color = spec.rgb(bg) },
    } });
    text.draw(
        atlas,
        s,
        .{ .x = x, .y = y, .w = pw, .h = h },
        label,
        12.0,
        .semibold,
        .center,
        spec.rgb(fg),
    );
}

fn drawSwitch(s: *zui.Scene, x: f32, y: f32, on: bool) void {
    const r = spec.SWITCH_HEIGHT * 0.5;
    s.item(0, .{ .box = .{
        .rect = .{ .x = x, .y = y, .w = spec.SWITCH_WIDTH, .h = spec.SWITCH_HEIGHT },
        .radii = @splat(r),
        .fill = .{ .color = spec.rgb(if (on) spec.PRIMARY else spec.SWITCH_OFF) },
    } });
    const knob_d = spec.SWITCH_HEIGHT - 4.0;
    const kx = if (on) x + spec.SWITCH_WIDTH - knob_d - 2.0 else x + 2.0;
    const kr: zui.Rect = .{ .x = kx, .y = y + 2.0, .w = knob_d, .h = knob_d };
    const krad: [4]f32 = @splat(knob_d * 0.5);
    s.item(0, .{ .shadow = .{ .rect = kr, .radii = krad, .shadow = spec.SHADOW_SMALL } });
    s.item(0, .{ .box = .{
        .rect = kr,
        .radii = krad,
        .fill = .{ .color = spec.rgb(spec.PRIMARY_TEXT) },
    } });
}

fn drawPrimaryButton(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    label: []const u8,
) void {
    const rect: zui.Rect = .{ .x = x, .y = y, .w = w, .h = h };
    s.item(0, .{ .shadow = .{ .rect = rect, .radii = @splat(8.0), .shadow = spec.SHADOW_SMALL } });
    s.item(0, .{ .box = .{
        .rect = rect,
        .radii = @splat(8.0),
        .fill = .{ .color = spec.rgb(spec.PRIMARY) },
    } });
    text.draw(
        atlas,
        s,
        rect,
        label,
        spec.FONT_SIZE,
        .semibold,
        .center,
        spec.rgb(spec.PRIMARY_TEXT),
    );
}

fn drawSecondaryButton(
    atlas: *zui.Atlas,
    s: *zui.Scene,
    text: *TextEngine,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    label: []const u8,
) void {
    const rect: zui.Rect = .{ .x = x, .y = y, .w = w, .h = h };
    s.item(0, .{ .box = .{
        .rect = rect,
        .radii = @splat(8.0),
        .fill = .{ .color = spec.rgb(spec.SECONDARY_BG) },
        .edge = .{ .color = spec.rgb(spec.SECONDARY_BORDER), .width = 1.0 },
    } });
    text.draw(
        atlas,
        s,
        rect,
        label,
        spec.FONT_SIZE,
        .semibold,
        .center,
        spec.rgb(spec.TEXT),
    );
}

fn inRect(px: f32, py: f32, x: f32, y: f32, w: f32, h: f32) bool {
    return px >= x and px < x + w and py >= y and py < y + h;
}
