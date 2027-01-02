// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const objc = @import("objc");
const api = @import("window.zig");
const uikit = @import("uikit.zig");
const log = std.log.scoped(.uikit);

const Id = objc.Id;
const Sel = objc.Sel;
const send = objc.send;
const classOf = objc.classOf;
const string = objc.string;
const utf8 = objc.utf8;

const type_library =
    "/System/Library/Frameworks/UniformTypeIdentifiers.framework/UniformTypeIdentifiers";
const without_ui: usize = 1 << 8;
const none: Id = null;

var save_name: Id = null;

extern "c" fn pthread_main_np() c_int;

pub fn ask(what: api.Ask, text: []const u8) void {
    if (pthread_main_np() == 0) return uikit.onMain(ask, .{ what, text });
    const w = uikit.current() orelse return;
    if (what == .link) return openLink(w, text);
    if (what == .local_network) return;
    _ = std.DynLib.open(type_library) catch return w.emit(.{ .refused = .file });
    if (save_name != null) send(void, save_name, "release", .{});
    save_name = if (what == .save) string(std.fs.path.basename(text)) else null;
    const folder = what == .directory or what == .save;
    const name = string(if (folder) "public.folder" else "public.item");
    defer send(void, name, "release", .{});
    const kind = send(Id, classOf("UTType"), "typeWithIdentifier:", .{name});
    const kinds = send(Id, classOf("NSArray"), "arrayWithObject:", .{kind});
    const made = send(Id, classOf("UIDocumentPickerViewController"), "alloc", .{});
    const picker = send(Id, made, "initForOpeningContentTypes:", .{kinds});
    defer send(void, picker, "release", .{});
    send(void, picker, "setDelegate:", .{w.view});
    send(void, picker, "setAllowsMultipleSelection:", .{@as(u8, @intFromBool(what == .files))});
    const present = "presentViewController:animated:completion:";
    send(void, w.controller, present, .{ picker, @as(u8, 1), none });
}

fn openLink(w: *api.Window, text: []const u8) void {
    const address = string(text);
    defer send(void, address, "release", .{});
    const url = send(Id, classOf("NSURL"), "URLWithString:", .{address});
    if (url == null) return w.emit(.{ .refused = .link });
    const app = send(Id, classOf("UIApplication"), "sharedApplication", .{});
    const options = send(Id, classOf("NSDictionary"), "dictionary", .{});
    const told = objc.block(&linked, "v12@?0B8");
    send(void, app, "openURL:options:completionHandler:", .{ url, options, told });
}

fn linked(_: *const objc.Block, opened: u8) callconv(.c) void {
    const w = uikit.current() orelse return;
    if (opened == 0) w.emit(.{ .refused = .link });
}

pub fn cancelled(_: Id, _: Sel, _: Id) callconv(.c) void {
    const w = uikit.current() orelse return;
    w.emit(.{ .picked = "" });
}

pub fn picked(_: Id, _: Sel, _: Id, urls: Id) callconv(.c) void {
    const w = uikit.current() orelse return;
    const paths = send(Id, classOf("NSMutableArray"), "array", .{});
    const marks = stored();
    for (0..send(usize, urls, "count", .{})) |at| {
        const url = send(Id, urls, "objectAtIndex:", .{at});
        const path = enter(url) orelse return w.emit(.{ .refused = .file });
        mark(marks, url, path);
        const free = if (save_name == null) path else freeName(path);
        send(void, paths, "addObject:", .{free orelse return w.emit(.{ .refused = .file })});
    }
    store(marks);
    const line_end = string("\n");
    defer send(void, line_end, "release", .{});
    w.emit(.{ .picked = utf8(send(Id, paths, "componentsJoinedByString:", .{line_end})) });
}

pub fn restore() void {
    const marks = stored();
    const kept = send(Id, marks, "allValues", .{});
    var renewed = false;
    for (0..send(usize, kept, "count", .{})) |at| {
        const data = send(Id, kept, "objectAtIndex:", .{at});
        var stale: u8 = 0;
        const resolve = "URLByResolvingBookmarkData:options:relativeToURL:" ++
            "bookmarkDataIsStale:error:";
        const args = .{ data, without_ui, none, &stale, none };
        const url = send(Id, classOf("NSURL"), resolve, args);
        const path = enter(url) orelse {
            log.warn("a kept file or folder gives no access", .{});
            continue;
        };
        if (stale == 0) continue;
        mark(marks, url, path);
        renewed = true;
    }
    if (renewed) store(marks);
}

fn enter(url: Id) Id {
    if (url == null) return null;
    _ = send(u8, url, "startAccessingSecurityScopedResource", .{});
    const path = send(Id, url, "path", .{});
    const manager = send(Id, classOf("NSFileManager"), "defaultManager", .{});
    return if (send(u8, manager, "isReadableFileAtPath:", .{path}) != 0) path else null;
}

fn mark(marks: Id, url: Id, path: Id) void {
    const make = "bookmarkDataWithOptions:includingResourceValuesForKeys:relativeToURL:error:";
    const data = send(Id, url, make, .{ @as(usize, 0), none, none, none });
    if (data == null) return log.warn("no bookmark for {s}", .{utf8(path)});
    send(void, marks, "setObject:forKey:", .{ data, path });
}

fn stored() Id {
    const key = string("zui.bookmarks");
    defer send(void, key, "release", .{});
    const defaults = send(Id, classOf("NSUserDefaults"), "standardUserDefaults", .{});
    const old = send(Id, defaults, "dictionaryForKey:", .{key});
    const marks = send(Id, classOf("NSMutableDictionary"), "dictionary", .{});
    if (old != null) send(void, marks, "addEntriesFromDictionary:", .{old});
    return marks;
}

fn store(marks: Id) void {
    const key = string("zui.bookmarks");
    defer send(void, key, "release", .{});
    const defaults = send(Id, classOf("NSUserDefaults"), "standardUserDefaults", .{});
    send(void, defaults, "setObject:forKey:", .{ marks, key });
}

fn freeName(folder: Id) Id {
    const name = utf8(save_name);
    const suffix = std.fs.path.extension(name);
    const stem = name[0 .. name.len - suffix.len];
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    var nth: usize = 1;
    while (true) : (nth += 1) {
        const args = .{ utf8(folder), stem, nth, suffix };
        const path = (if (nth == 1)
            std.fmt.bufPrintSentinel(&buffer, "{s}/{s}", .{ args[0], name }, 0)
        else
            std.fmt.bufPrintSentinel(&buffer, "{s}/{s} {d}{s}", args, 0)) catch return null;
        if (std.c.access(path.ptr, 0) == 0) continue;
        return send(Id, string(path), "autorelease", .{});
    }
}
