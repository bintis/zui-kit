// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const fonts = @import("fonts.zig");
const xml = @import("fonts_xml.zig");

const Allocator = std.mem.Allocator;
const linux = std.os.linux;
const heap = std.heap.c_allocator;
const log = std.log.scoped(.fonts);

pub const font_list = "/system/etc/fonts.xml";
pub const font_dir = "/system/fonts/";
pub const config: enum { off, live, freed } = .off;
pub const Cover = c.FT_Face;
pub const Set = struct { tag: [8]u8 = @splat(0), len: u8 = 0 };

pub fn covers(cover: Cover, scalar: u21) bool {
    return c.FT_Get_Char_Index(cover, scalar) != 0;
}

const Held = struct { path: [:0]u8, index: u32, face: c.FT_Face, color: bool };

pub const System = struct {
    library: c.FT_Library,
    loaded: bool = false,
    text: []const u8 = &.{},
    catalog: xml.Catalog = .{},
    order: []u32 = &.{},
    held: std.ArrayList(Held) = .empty,

    pub fn init() error{Unavailable}!System {
        var library: c.FT_Library = null;
        if (c.FT_Init_FreeType(&library) != 0) return error.Unavailable;
        return .{ .library = library };
    }

    pub fn deinit(s: *System) void {
        for (s.held.items) |held| {
            _ = c.FT_Done_Face(held.face);
            heap.free(held.path);
        }
        s.held.deinit(heap);
        s.catalog.deinit(heap);
        heap.free(s.order);
        if (s.text.len > 0) _ = linux.munmap(s.text.ptr, s.text.len);
        _ = c.FT_Done_FreeType(s.library);
    }

    pub fn drop(_: *System, _: Allocator, _: fonts.Found) void {}

    pub fn registerBytes(_: *System, _: []const u8) void {}

    pub fn registerFile(_: *System, _: Allocator, _: []const u8) void {}

    pub fn chain(
        s: *System,
        gpa: Allocator,
        families: []const []const u8,
        weight: u16,
        italic: bool,
        language: []const u8,
    ) ?fonts.Found {
        s.load();
        var found: fonts.Found = .{ .set = .{}, .entries = .empty };
        const tag = xml.preferredTag(language);
        const len = @min(tag.len, found.set.tag.len);
        for (found.set.tag[0..len], tag[0..len]) |*to, from| to.* = from;
        found.set.len = @intCast(len);
        for (families) |raw| {
            const name = std.mem.trim(u8, raw, " \t\"");
            const named = s.catalog.find(name) orelse continue;
            const font = s.catalog.pick(named.family, named.weight orelse weight, italic) orelse
                continue;
            _ = s.keep(gpa, &found, font);
        }
        if (found.entries.items.len == 0) {
            if (s.catalog.find("sans-serif")) |named| {
                const font = s.catalog.pick(named.family, weight, italic);
                if (font) |picked| _ = s.keep(gpa, &found, picked);
            }
        }
        if (found.entries.items.len > 0) return found;
        const family = if (families.len > 0) families[0] else "sans-serif";
        const empty = s.catalog.families.items.len == 0;
        const reason = if (empty) font_list ++ " gives no family" else font_dir ++ " opens no font";
        log.warn("no system font for family {s}: {s}", .{ family, reason });
        found.entries.deinit(gpa);
        return null;
    }

    pub fn fallback(s: *System, gpa: Allocator, found: *fonts.Found, scalar: u21) ?usize {
        s.load();
        const order = s.catalog.fallbacks(found.set.tag[0..found.set.len], s.order);
        for (order) |family| {
            const font = s.catalog.pick(family, 400, false) orelse continue;
            const held = s.hold(font) orelse continue;
            if (!covers(held.face, scalar)) continue;
            return s.keep(gpa, found, font);
        }
        return null;
    }

    fn load(s: *System) void {
        if (s.loaded) return;
        s.loaded = true;
        s.text = mapFile(font_list) orelse return;
        s.catalog = xml.Catalog.parse(heap, s.text) catch .{};
        s.order = heap.alloc(u32, s.catalog.families.items.len) catch &.{};
    }

    fn keep(s: *System, gpa: Allocator, found: *fonts.Found, font: xml.Font) ?usize {
        const held = s.hold(font) orelse return null;
        for (found.entries.items, 0..) |entry, position| {
            if (entry.index != held.index) continue;
            if (std.mem.eql(u8, entry.path, held.path)) return position;
        }
        found.entries.append(gpa, .{
            .path = held.path,
            .index = @intCast(held.index),
            .cover = held.face,
            .color = held.color,
        }) catch return null;
        return found.entries.items.len - 1;
    }

    fn hold(s: *System, font: xml.Font) ?Held {
        for (s.held.items) |held| {
            if (held.index != font.index) continue;
            if (std.mem.eql(u8, held.path[font_dir.len..], font.file)) return held;
        }
        const path = heap.allocSentinel(u8, font_dir.len + font.file.len, 0) catch return null;
        _ = std.fmt.bufPrint(path, "{s}{s}", .{ font_dir, font.file }) catch unreachable;
        var face: c.FT_Face = null;
        if (c.FT_New_Face(s.library, path.ptr, @intCast(font.index), &face) != 0) {
            heap.free(path);
            return null;
        }
        const color = face.*.face_flags & c.FT_FACE_FLAG_COLOR != 0;
        const held: Held = .{ .path = path, .index = font.index, .face = face, .color = color };
        s.held.append(heap, held) catch {
            _ = c.FT_Done_Face(face);
            heap.free(path);
            return null;
        };
        return held;
    }
};

fn mapFile(path: [*:0]const u8) ?[]const u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: linux.fd_t = @intCast(rc);
    defer _ = linux.close(fd);
    const end = linux.lseek(fd, 0, linux.SEEK.END);
    if (linux.errno(end) != .SUCCESS or end == 0) return null;
    const length: usize = @intCast(end);
    const mapped = linux.mmap(null, length, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0);
    if (linux.errno(mapped) != .SUCCESS) return null;
    const bytes: [*]const u8 = @ptrFromInt(mapped);
    return bytes[0..length];
}
