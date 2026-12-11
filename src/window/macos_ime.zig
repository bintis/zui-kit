// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const objc = @import("objc");
const macos = @import("macos.zig");
const apple_text = @import("apple_text.zig");

const Id = objc.Id;
const Sel = objc.Sel;
const Point = objc.Point;
const Rect = objc.Rect;
const nothing = objc.nothing;
const send = objc.send;
const classOf = objc.classOf;
const string = objc.string;
const utf8 = objc.utf8;

pub const Range = apple_text.Range;
pub const not_found = apple_text.not_found;
pub const empty_range = apple_text.empty_range;
const utf8ToUtf16 = apple_text.utf8ToUtf16;
const utf16ToUtf8 = apple_text.utf16ToUtf8;

pub const State = struct {
    marked: std.ArrayList(u8) = .empty,
    marked_loc: usize = 0,
    has_marked: bool = false,

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.marked.deinit(gpa);
        s.* = .{};
    }
};

const range_sig = "{_NSRange=QQ}";
const rect_sig = "{CGRect={CGPoint=dd}{CGSize=dd}}";

pub const methods = .{
    .{ "acceptsFirstResponder", &acceptsFirstResponder, "c@:" },
    .{ "keyDown:", &keyDown, "v@:@" },
    .{ "doCommandBySelector:", &doCommandBySelector, "v@::" },
    .{ "cursorUpdate:", &cursorUpdate, "v@:@" },
    .{ "insertText:replacementRange:", &insertText, "v@:@" ++ range_sig },
    .{
        "setMarkedText:selectedRange:replacementRange:",
        &setMarkedText,
        "v@:@" ++ range_sig ++ range_sig,
    },
    .{ "unmarkText", &unmarkText, "v@:" },
    .{ "selectedRange", &selectedRange, range_sig ++ "@:" },
    .{ "markedRange", &markedRange, range_sig ++ "@:" },
    .{ "hasMarkedText", &hasMarkedText, "c@:" },
    .{
        "attributedSubstringForProposedRange:actualRange:",
        &attributedSubstring,
        "@@:" ++ range_sig ++ "^" ++ range_sig,
    },
    .{ "validAttributesForMarkedText", &validAttributes, "@@:" },
    .{
        "firstRectForCharacterRange:actualRange:",
        &firstRect,
        rect_sig ++ "@:" ++ range_sig ++ "^" ++ range_sig,
    },
    .{ "characterIndexForPoint:", &characterIndex, "Q@:{CGPoint=dd}" },
    .{ "draggingEntered:", &draggingEntered, "Q@:@" },
    .{ "performDragOperation:", &performDragOperation, "c@:@" },
    .{ "viewDidChangeEffectiveAppearance", &appearanceChanged, "v@:" },
};

pub fn attachProtocols(class_name: [*:0]const u8) void {
    objc.adopt(class_name, &.{ "NSTextInputClient", "NSDraggingDestination" });
}

pub fn registerDragTypes(view: Id) void {
    if (view == null) return;
    const kind = string("public.file-url");
    defer send(void, kind, "release", .{});
    const arr = send(Id, classOf("NSArray"), "arrayWithObject:", .{kind});
    send(void, view, "registerForDraggedTypes:", .{arr});
}

pub fn discard(w: *macos.Window) void {
    if (w.ime.has_marked) {
        w.ime.marked.clearRetainingCapacity();
        w.ime.has_marked = false;
        w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
    }
    if (w.render_view) |rv| {
        if (send(Id, rv, "inputContext", .{})) |ctx| {
            send(void, ctx, "discardMarkedText", .{});
        }
    }
}

fn extractText(obj: Id) []const u8 {
    if (obj == null) return "";
    const attr_cls = classOf("NSAttributedString");
    const str = if (attr_cls != null and send(u8, obj, "isKindOfClass:", .{attr_cls}) != 0)
        send(Id, obj, "string", .{})
    else
        obj;
    return utf8(str);
}

fn acceptsFirstResponder(_: Id, _: Sel) callconv(.c) u8 {
    return 1;
}

fn doCommandBySelector(_: Id, _: Sel, _: Sel) callconv(.c) void {}

fn cursorUpdate(self: Id, _: Sel, _: Id) callconv(.c) void {
    if (macos.viewOwner(self)) |w| w.applyCursor();
}

fn appearanceChanged(self: Id, _: Sel) callconv(.c) void {
    if (macos.viewOwner(self)) |w| w.refreshAppearance();
}

fn keyDown(self: Id, _: Sel, event: Id) callconv(.c) void {
    const w = macos.viewOwner(self) orelse return;
    if (w.text_input == null or event == null) return;
    const arr = send(Id, classOf("NSArray"), "arrayWithObject:", .{event});
    send(void, self, "interpretKeyEvents:", .{arr});
}

fn insertText(self: Id, _: Sel, text_obj: Id, _: Range) callconv(.c) void {
    const w = macos.viewOwner(self) orelse return;
    if (w.ime.has_marked) {
        w.ime.marked.clearRetainingCapacity();
        w.ime.has_marked = false;
        w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
    }
    const text = extractText(text_obj);
    if (!apple_text.printable(text)) return;
    w.emit(.{ .text = text });
}

fn setMarkedText(self: Id, _: Sel, text_obj: Id, selected: Range, _: Range) callconv(.c) void {
    const w = macos.viewOwner(self) orelse return;
    const text = extractText(text_obj);
    if (text.len == 0) {
        if (w.ime.has_marked) {
            w.ime.marked.clearRetainingCapacity();
            w.ime.has_marked = false;
            w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
        }
        return;
    }
    w.ime.marked.clearRetainingCapacity();
    w.ime.marked.appendSlice(w.gpa, text) catch return;
    w.ime.has_marked = true;
    w.ime.marked_loc = if (w.text_input) |ti| apple_text.selection(ti).location else 0;
    w.emit(.{ .preedit = apple_text.preedit(w.ime.marked.items, selected) });
}

fn unmarkText(self: Id, _: Sel) callconv(.c) void {
    const w = macos.viewOwner(self) orelse return;
    if (!w.ime.has_marked) return;
    w.ime.marked.clearRetainingCapacity();
    w.ime.has_marked = false;
    w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
}

fn selectedRange(self: Id, _: Sel) callconv(.c) Range {
    const w = macos.viewOwner(self) orelse return empty_range;
    return apple_text.selection(w.text_input orelse return empty_range);
}

fn markedRange(self: Id, _: Sel) callconv(.c) Range {
    const w = macos.viewOwner(self) orelse return empty_range;
    if (!w.ime.has_marked) return empty_range;
    const len = utf8ToUtf16(w.ime.marked.items, w.ime.marked.items.len);
    return .{ .location = w.ime.marked_loc, .length = len };
}

fn hasMarkedText(self: Id, _: Sel) callconv(.c) u8 {
    const w = macos.viewOwner(self) orelse return 0;
    return @intFromBool(w.ime.has_marked);
}

fn attributedSubstring(self: Id, _: Sel, proposed: Range, actual: ?*Range) callconv(.c) Id {
    if (actual) |out| out.* = empty_range;
    const w = macos.viewOwner(self) orelse return null;
    const ti = w.text_input orelse return null;
    if (proposed.location == not_found or proposed.length == 0) return null;
    const start = utf16ToUtf8(ti.text, proposed.location);
    const end = utf16ToUtf8(ti.text, proposed.location +| proposed.length);
    if (start >= end) return null;
    if (actual) |out| {
        const loc = utf8ToUtf16(ti.text, start);
        const len = utf8ToUtf16(ti.text[start..end], end - start);
        out.* = .{ .location = loc, .length = len };
    }
    const ns_str = string(ti.text[start..end]);
    defer send(void, ns_str, "release", .{});
    const attr_cls = classOf("NSAttributedString") orelse return null;
    const made = send(Id, send(Id, attr_cls, "alloc", .{}), "initWithString:", .{ns_str});
    return send(Id, made, "autorelease", .{});
}

fn validAttributes(_: Id, _: Sel) callconv(.c) Id {
    return send(Id, classOf("NSArray"), "array", .{});
}

fn firstRect(self: Id, _: Sel, range: Range, actual: ?*Range) callconv(.c) Rect {
    if (actual) |out| out.* = range;
    const w = macos.viewOwner(self) orelse return .{};
    const win_frame = objc.rect(w.window, "frame");
    const root = send(Id, w.window, "contentView", .{});
    const content_frame = objc.rect(root, "frame");
    const cx: f64 = if (w.text_input) |ti| ti.caret.x else 0;
    const cy: f64 = if (w.text_input) |ti| ti.caret.y else 0;
    const cw: f64 = @max(if (w.text_input) |ti| @as(f64, ti.caret.w) else 1, 1);
    const ch: f64 = @max(if (w.text_input) |ti| @as(f64, ti.caret.h) else 16, 1);
    const sx = win_frame.origin.x + content_frame.origin.x + cx;
    const sy = win_frame.origin.y + content_frame.origin.y + content_frame.size.y - cy - ch;
    return .{ .origin = .{ .x = sx, .y = sy }, .size = .{ .x = cw, .y = ch } };
}

fn characterIndex(_: Id, _: Sel, _: Point) callconv(.c) usize {
    return not_found;
}

fn draggingEntered(_: Id, _: Sel, sender: Id) callconv(.c) usize {
    const pb = send(Id, sender, "draggingPasteboard", .{}) orelse return 0;
    const url_cls = classOf("NSURL") orelse return 0;
    const classes = send(Id, classOf("NSArray"), "arrayWithObject:", .{url_cls});
    const ok = send(u8, pb, "canReadObjectForClasses:options:", .{ classes, nothing });
    return if (ok != 0) 1 else 0;
}

fn performDragOperation(self: Id, _: Sel, sender: Id) callconv(.c) u8 {
    const w = macos.viewOwner(self) orelse return 0;
    const pb = send(Id, sender, "draggingPasteboard", .{}) orelse return 0;
    const url_cls = classOf("NSURL") orelse return 0;
    const classes = send(Id, classOf("NSArray"), "arrayWithObject:", .{url_cls});
    const objs = send(Id, pb, "readObjectsForClasses:options:", .{ classes, nothing }) orelse
        return 0;
    const count = send(usize, objs, "count", .{});
    if (count == 0) return 0;
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(w.gpa);
    for (0..count) |i| {
        const url = send(Id, objs, "objectAtIndex:", .{i}) orelse continue;
        if (send(u8, url, "isFileURL", .{}) == 0) continue;
        const path = utf8(send(Id, url, "path", .{}));
        if (path.len > 0) paths.append(w.gpa, path) catch break;
    }
    if (paths.items.len == 0) return 0;
    w.emit(.{ .files = paths.items });
    return 1;
}
