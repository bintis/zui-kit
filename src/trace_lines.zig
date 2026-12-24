// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT

const std = @import("std");
const units = @import("units.zig");

pub fn writeFrame(
    w: *std.Io.Writer,
    head: [7]u64,
    spent: *const units.Meter.Spent,
    work: units.Work,
    gate: units.FrameGate,
) !void {
    try w.writeAll("frame");
    for (head) |value| try w.print("\t{d}", .{value});
    for (std.enums.values(units.Phase)) |phase| {
        try w.print("\t{t}_us={d}", .{ phase, spent.get(phase) / std.time.ns_per_us });
    }
    try units.writeFields(w, work);
    const marks = .{ gate.vsync_ns orelse 0, gate.cb_ns, gate.in_ns, @intFromBool(gate.timed) };
    try w.print("\tvsync_ns={d}\tcb_ns={d}\tin_ns={d}\ttimed={d}", marks);
    try w.print("\tcb_cpu_ns={d}\tgo_cpu_ns={d}\n", .{ gate.cb_cpu_ns, gate.go_cpu_ns });
}

pub const Use = struct {
    cpu_ns: u64 = 0,
    read: u64 = 0,
    turns: [2]u64 = @splat(0),

    pub fn now() Use {
        const cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        return .{ .cpu_ns = cpu_ns, .read = units.faults(.disk), .turns = units.switches() };
    }
};

pub fn tellTap(tap_ns: u64, marks: [3]u64, from: Use, idle: [2]u64, glyphs_ns: u64) void {
    const us = std.time.ns_per_us;
    const now_ns = units.clock(.MONOTONIC);
    if (now_ns -| tap_ns <= 2 * std.time.ns_per_ms) return;
    const line = "tap at {d} ns: frame {d}, paint {d}, sent {d}, present {d} us after it, " ++
        "idle work {d} us, ended {d} us before it, cpu {d}, glyphs {d} us, " ++
        "{d} pages read, {d} sleeps, {d} times put off the CPU";
    const use: Use = .now();
    std.log.scoped(.app).info(line, .{
        tap_ns,
        (marks[0] -| tap_ns) / us,
        (marks[1] -| tap_ns) / us,
        (marks[2] -| tap_ns) / us,
        (now_ns -| tap_ns) / us,
        (idle[1] -| idle[0]) / us,
        (tap_ns -| idle[1]) / us,
        (use.cpu_ns -| from.cpu_ns) / us,
        glyphs_ns / us,
        use.read -| from.read,
        use.turns[0] -| from.turns[0],
        use.turns[1] -| from.turns[1],
    });
}

pub const Hover = struct {
    at_ns: u64 = 0,
    marks: [3]u64 = @splat(0),
    sent_ms: u32 = 0,
    before_ns: u64 = 0,
    idle: [2]u64 = @splat(0),

    pub fn tell(h: *Hover, callback_ns: u64) void {
        const from_ns = h.at_ns;
        if (from_ns == 0) return;
        defer h.at_ns = 0;
        const us = std.time.ns_per_us;
        const took_us = (h.marks[2] -| from_ns) / us;
        const late = took_us > 3000 or (h.sent_ms > 3 and h.sent_ms <= 100);
        const shown = callback_ns > h.marks[2];
        const quick = callback_ns == 0 or (shown and callback_ns -| from_ns <= 4000 * us);
        if ((!late and quick) or took_us > (@as(u64, h.sent_ms) + 1) * 1000) return;
        const line = "hover at {d} ns: frame start {d}, present {d} us after the move, " ++
            "sent {d} ms ago, paint {d}, frame callback {d} us after it (0: none yet), " ++
            "callback before it {d} us earlier, idle work {d} us, ended {d} us before it";
        std.log.scoped(.app).info(line, .{
            from_ns,
            (h.marks[0] -| from_ns) / us,
            took_us,
            h.sent_ms,
            (h.marks[1] -| from_ns) / us,
            if (shown) (callback_ns - from_ns) / us else 0,
            (from_ns -| h.before_ns) / us,
            (h.idle[1] -| h.idle[0]) / us,
            (from_ns -| h.idle[1]) / us,
        });
    }
};

threadlocal var rested: [2]u64 = @splat(0);

pub const Owners = struct {
    faces: u64 = 0,
    layouts: u64 = 0,
    layout_bytes: u64 = 0,
    scene_lists: u64 = 0,
    boxes: u64 = 0,
    glyph_lists: u64 = 0,
    arenas: u64 = 0,
    decoded: u64 = 0,
    freetype: u64 = 0,
    harfbuzz: i64 = 0,
    xkb: i64 = 0,
    vulkan: u64 = 0,
    maps: u64 = 0,

    pub fn tell(told: *Owners, now: Owners) void {
        const at: [2]u64 = .{ units.clock(.MONOTONIC), units.clock(.THREAD_CPUTIME_ID) };
        std.log.scoped(.app).info("render thread at rest: {d} us of CPU in the last {d} ms", .{
            (at[1] - rested[1]) / std.time.ns_per_us,
            (at[0] - rested[0]) / std.time.ns_per_ms,
        });
        rested = at;
        var moved = false;
        inline for (@typeInfo(Owners).@"struct".field_names) |name| {
            const step = @as(i128, @field(now, name)) - @field(told, name);
            moved = moved or @abs(step) >= 128 * 1024;
        }
        if (!moved) return;
        told.* = now;
        var buffer: [512]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buffer);
        units.writeFields(&w, now) catch return;
        writeNotes(&w) catch return;
        const line = "memory owners at rest: {d} KiB of heap in use{s}";
        const heap = @divTrunc(units.heapInUse(), 1024);
        std.log.scoped(.app).info(line, .{ heap, w.buffered() });
    }
};

pub fn writeOwners(w: *std.Io.Writer, heap: units.Heap, kit: Owners) std.Io.Writer.Error!void {
    try units.writeFields(w, heap);
    try units.writeFields(w, kit);
    try writeNotes(w);
    try w.writeByte('\n');
}

fn writeNotes(w: *std.Io.Writer) std.Io.Writer.Error!void {
    for (&units.notes) |*slot| if (slot.load(.acquire)) |told| {
        for (told.names, &told.bytes) |name, *bytes| {
            if (name.len != 0) try w.print("\t{s}={d}", .{ name, bytes.load(.monotonic) });
        }
    };
}

test "a frame trace line keeps its seven leading fields, names each phase, then the frame times" {
    var spent: units.Meter.Spent = .initFill(0);
    for (std.enums.values(units.Phase), 1..) |phase, at| spent.set(phase, at * 1000 + 999);
    var buffer: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    const work: units.Work = .{ .shapes = 106, .new_glyphs = 200, .face_opens = 2, .minflt = 1810 };
    const times: units.FrameGate = .{
        .vsync_ns = 733_000,
        .cb_ns = 733_400,
        .in_ns = 731_000,
        .timed = true,
        .cb_cpu_ns = 52_000,
        .go_cpu_ns = 52_300,
    };
    try writeFrame(&w, .{ 734_000, 49_000, 11, 12, 1004, 2, 10 }, &spent, work, times);
    try std.testing.expectEqualStrings("frame\t734000\t49000\t11\t12\t1004\t2\t10" ++
        "\tevent_us=1\tcompose_us=2\tlayout_us=3\tshape_us=4\tglyph_us=5" ++
        "\tpaint_us=6\tpicture_us=7\tsubmit_us=8\ttrace_us=9" ++
        "\tshapes=106\tnew_glyphs=200\tface_opens=2\tnew_chains=0\tserved=0\tserved_ns=0" ++
        "\ttaken=0\town=0\town_ns=0\tmiss_new=0\tmiss_limit=0\tchain_key=0" ++
        "\tminflt=1810\tvsync_ns=733000\tcb_ns=733400\tin_ns=731000\ttimed=1" ++
        "\tcb_cpu_ns=52000\tgo_cpu_ns=52300\n", w.buffered());
    const most = std.math.maxInt(u64);
    spent = .initFill(most);
    w = .fixed(&buffer);
    var full: units.Work = .{};
    inline for (@typeInfo(units.Work).@"struct".field_names) |name| @field(full, name) = most;
    const top: units.FrameGate = .{
        .vsync_ns = most,
        .cb_ns = most,
        .in_ns = most,
        .timed = true,
        .cb_cpu_ns = most,
        .go_cpu_ns = most,
    };
    try writeFrame(&w, @splat(most), &spent, full, top);
    try std.testing.expect(std.mem.endsWith(u8, w.buffered(), "\n"));
}

test "the owners at rest are told again only after one of them moves by 128 KiB" {
    var told: Owners = .{ .boxes = 300 * 1024 };
    told.tell(.{ .boxes = 173 * 1024 });
    try std.testing.expectEqual(@as(u64, 300 * 1024), told.boxes);
    told.tell(.{ .boxes = 172 * 1024 });
    try std.testing.expectEqual(@as(u64, 172 * 1024), told.boxes);
}

test "a memory trace line ends with the heap values, the kit owners and the notes of the host" {
    var told: units.Notes = .{ .names = .{ "held", "", "sqlite", "" } };
    told.bytes[0].store(512, .monotonic);
    told.bytes[2].store(64, .monotonic);
    units.notes[1].store(&told, .release);
    defer units.notes[1].store(null, .release);
    const heap: units.Heap = .{ .minflt = 1, .anon = 2, .uordblks = 3, .fordblks = 4, .hblkhd = 5 };
    const kit: Owners = .{
        .faces = 6,
        .layouts = 7,
        .layout_bytes = 8,
        .scene_lists = 9,
        .boxes = 10,
        .glyph_lists = 11,
        .arenas = 12,
        .decoded = 13,
        .freetype = 14,
        .harfbuzz = 15,
        .xkb = 16,
        .vulkan = 17,
    };
    var buffer: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try writeOwners(&w, heap, kit);
    try std.testing.expectEqualStrings("\tminflt=1\tanon=2\tuordblks=3\tfordblks=4" ++
        "\thblkhd=5\tfaces=6\tlayouts=7\tlayout_bytes=8\tscene_lists=9\tboxes=10" ++
        "\tglyph_lists=11\tarenas=12\tdecoded=13\tfreetype=14\tharfbuzz=15\txkb=16" ++
        "\tvulkan=17\tmaps=0\theld=512\tsqlite=64\n", w.buffered());
}
