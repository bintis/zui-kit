// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const fonts = @import("fonts.zig");

const Allocator = std.mem.Allocator;
const zero = fonts.zero;
const log = std.log.scoped(.fonts);
var dir: []const u8 = "";
pub var config: enum { off, live, freed } =
    if (@import("../features.zig").active.release_fontconfig) .live else .off;

pub fn add(directory: []const u8) void {
    dir = directory;
    if (config == .freed) config = .live;
    var buffer: [1024]u8 = undefined;
    if (c.FcConfigAppFontAddDir(null, zero(&buffer, directory)) != c.FcFalse) return;
    log.warn("fontconfig did not add the fonts in {s}", .{directory});
}

pub const Cover = []const Leaf;
pub const Set = void;
const Leaf = struct { base: c.FcChar32, bits: [8]c.FcChar32 };
const Kept = struct { own: *c.FcPattern, entry: fonts.Entry };
const heap = std.heap.c_allocator;

const word_bits = @bitSizeOf(c.FcChar32);
const leaf_words = @typeInfo(@FieldType(Leaf, "bits")).array.len;
const leaf_scalars = leaf_words * word_bits;

fn pageOrder(page: u32, leaf: Leaf) std.math.Order {
    return std.math.order(page, leaf.base / leaf_scalars);
}

pub fn covers(cover: Cover, scalar: u21) bool {
    const page = scalar / leaf_scalars;
    const at = std.sort.lowerBound(Leaf, cover, @as(u32, page), pageOrder);
    if (at == cover.len or cover[at].base / leaf_scalars != page) return false;
    const offset = scalar % leaf_scalars;
    const word = cover[at].bits[offset / word_bits];
    const bit: u5 = @intCast(scalar % word_bits);
    return (word >> bit) & 1 != 0;
}

fn coverOf(charset: *c.FcCharSet) !Cover {
    var leaves: std.ArrayList(Leaf) = .empty;
    errdefer leaves.deinit(heap);
    var next: c.FcChar32 = 0;
    var leaf: Leaf = .{ .base = 0, .bits = @splat(0) };
    leaf.base = c.FcCharSetFirstPage(charset, &leaf.bits, &next);
    while (leaf.base != c.FC_CHARSET_DONE) {
        try leaves.append(heap, leaf);
        leaf.base = c.FcCharSetNextPage(charset, &leaf.bits, &next);
    }
    return leaves.toOwnedSlice(heap);
}

pub const System = struct {
    kept: std.ArrayList(Kept) = .empty,

    pub fn init() error{Unavailable}!System {
        return .{};
    }

    pub fn deinit(s: *System) void {
        for (s.kept.items) |held| {
            heap.free(held.entry.cover);
            c.FcPatternDestroy(held.own);
        }
        s.kept.deinit(heap);
    }

    pub fn drop(_: *System, _: Allocator, _: fonts.Found) void {}

    fn keep(s: *System, p: ?*c.FcPattern) Allocator.Error!?fonts.Entry {
        var file: [*c]c.FcChar8 = null;
        var index: c_int = 0;
        var charset: ?*c.FcCharSet = null;
        var color: c.FcBool = c.FcFalse;
        if (c.FcPatternGetString(p, c.FC_FILE, 0, &file) != c.FcResultMatch) return null;
        if (c.FcPatternGetCharSet(p, c.FC_CHARSET, 0, &charset) != c.FcResultMatch) return null;
        _ = c.FcPatternGetInteger(p, c.FC_INDEX, 0, &index);
        _ = c.FcPatternGetBool(p, c.FC_COLOR, 0, &color);
        const path = std.mem.span(file);
        for (s.kept.items) |held| {
            const same = held.entry.index == index and std.mem.eql(u8, held.entry.path, path);
            if (same) return held.entry;
        }
        const own = c.FcPatternCreate() orelse return null;
        var copy: [*c]c.FcChar8 = null;
        _ = c.FcPatternAddString(own, c.FC_FILE, file);
        const named = c.FcPatternGetString(own, c.FC_FILE, 0, &copy) == c.FcResultMatch;
        errdefer c.FcPatternDestroy(own);
        if (!named) {
            c.FcPatternDestroy(own);
            return null;
        }
        const cover = try coverOf(charset.?);
        errdefer heap.free(cover);
        const entry: fonts.Entry = .{
            .path = std.mem.span(copy),
            .index = index,
            .cover = cover,
            .color = color != c.FcFalse,
        };
        try s.kept.append(heap, .{ .own = own, .entry = entry });
        return entry;
    }

    pub fn fallback(_: *System, _: Allocator, _: *fonts.Found, _: u21) ?usize {
        return null;
    }

    pub fn registerBytes(_: *System, _: []const u8) void {}

    pub fn registerFile(_: *System, _: Allocator, path: []const u8) void {
        if (config != .off) return;
        var buffer: [1024]u8 = undefined;
        if (c.FcConfigAppFontAddFile(null, zero(&buffer, path)) != c.FcFalse) return;
        log.warn("fontconfig did not add the font {s}", .{path});
    }

    pub fn chain(
        s: *System,
        gpa: Allocator,
        families: []const []const u8,
        weight: u16,
        italic: bool,
        language: []const u8,
    ) ?fonts.Found {
        if (config == .freed and dir.len > 0) add(dir);
        if (config == .freed) config = .live;
        const pattern = c.FcPatternCreate() orelse return null;
        defer c.FcPatternDestroy(pattern);
        var buffer: [1024]u8 = undefined;
        for (families) |name| _ = c.FcPatternAddString(pattern, c.FC_FAMILY, zero(&buffer, name));
        _ = c.FcPatternAddString(pattern, c.FC_FAMILY, "sans-serif");
        _ = c.FcPatternAddInteger(pattern, c.FC_WEIGHT, c.FcWeightFromOpenType(@intCast(weight)));
        if (italic) _ = c.FcPatternAddInteger(pattern, c.FC_SLANT, c.FC_SLANT_ITALIC);
        _ = c.FcPatternAddBool(pattern, c.FC_VARIABLE, c.FcFalse);
        if (language.len > 0) _ = c.FcPatternAddString(pattern, c.FC_LANG, zero(&buffer, language));
        _ = c.FcConfigSubstitute(null, pattern, c.FcMatchPattern);
        c.FcDefaultSubstitute(pattern);
        var result: c.FcResult = undefined;
        const sorted = c.FcFontSort(null, pattern, c.FcTrue, null, &result) orelse return null;
        defer c.FcFontSetDestroy(sorted);
        var found: fonts.Found = .{ .set = {}, .entries = .empty };
        for (sorted.*.fonts[0..@intCast(sorted.*.nfont)]) |p| {
            const kept = s.keep(p) catch |err| {
                log.warn("the font chain stops early: {s}", .{@errorName(err)});
                break;
            };
            const entry = kept orelse continue;
            found.entries.append(gpa, entry) catch |err| {
                log.warn("the font chain stops early: {s}", .{@errorName(err)});
                break;
            };
        }
        if (found.entries.items.len > 0) return found;
        found.entries.deinit(gpa);
        return null;
    }
};
