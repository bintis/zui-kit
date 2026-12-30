// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT

const std = @import("std");
const loop = @import("loop");
const units = @import("units.zig");
const us = std.time.ns_per_us;
const tap_late_ns = 2 * std.time.ns_per_ms;
const hover_late_ns = 3 * std.time.ns_per_ms;
const slow_cpu_us = 1000;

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
        const turns = units.ThreadUse.now().turns;
        return .{ .cpu_ns = cpu_ns, .read = units.faults(.disk), .turns = turns };
    }
};

pub const Turn = struct {
    began_us: u64 = 0,
    cpu_us: u64 = 0,
    laid: @FieldType(units.Parts, "laid") = @splat(.{}),
    waits: @FieldType(units.Parts, "waits") = @splat(.{}),
    image: [2]u64 = @splat(0),
    wait: ?[3]u64 = null,
    took: units.Meter.Spent = .initFill(0),
    read: units.Meter.Spent = .initFill(0),

    pub fn format(t: Turn, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("; turn began {d} us before it", .{t.began_us});
        const waited = ", {d} us queued for a CPU since the input before, " ++
            "the last turn over 500 us took {d} us and ended {d} us before it";
        if (t.wait) |wait| try w.print(waited, .{ wait[0], wait[1], wait[2] });
        try w.print(", {d} us of CPU in {d} us since the last image", .{ t.image[0], t.image[1] });
        for (std.enums.values(units.Phase)) |phase| {
            const part = .{ phase, t.took.get(phase) / us, t.read.get(phase) };
            if (part[1] + part[2] != 0) try w.print(", {t} {d} us {d} read", part);
        }
        for (t.laid) |one| if (one.why != .none)
            try w.print(", part {d} laid out: {t}", .{ one.scene, one.why });
        const paused = ", {t} of part {d} took {d} us, since the paint began {d} us of CPU, " ++
            "{d} pages in, {d} sleeps, {d} blocks read";
        for (t.waits) |one| if (one.at != .none) {
            const cpu_us, const pages, const sleeps, const blocks = one.since;
            const told = .{ one.at, one.scene, one.took_us, cpu_us, pages, sleeps, blocks };
            try w.print(paused, told);
        };
    }
};

pub const Trail = struct {
    turns: [2]u64 = @splat(0),
    before: [2]u64 = @splat(0),
    use: Use = .{},
    lit_ns: u64 = 0,
    cpu_ns: u64 = 0,
    hovered: Hover = .{},
    queued: [2]u64 = @splat(0),
    turn: [3]u64 = @splat(0),

    pub fn begin(t: *Trail, turn_ns: u64, tap_ns: u64, hover_ns: u64, cpu_ns: u64) void {
        if (tap_ns != 0) {
            t.use, t.turns[0] = .{ .now(), turn_ns };
            units.parts.start(tap_ns, tap_ns +| tap_late_ns);
        } else if (hover_ns > turn_ns) {
            t.turns[1], t.cpu_ns = .{ turn_ns, cpu_ns };
            units.parts.start(hover_ns, hover_ns + hover_late_ns);
        } else return;
        if (t.turn[0] == turn_ns) return;
        t.turn = .{ turn_ns, loop.long_turn[0], loop.long_turn[1] };
        t.queued = .{ t.queued[1], units.words("/proc/thread-self/schedstat")[1] };
    }

    pub fn shown(t: *Trail, hovered: Hover, now: [2]u64) void {
        const same = hovered.marks[0] <= hovered.at_ns;
        t.hovered = hovered;
        const turn_ns = if (same) hovered.marks[0] else t.turns[1];
        t.hovered.turn = t.turnOf(hovered.at_ns, turn_ns, now, now[0] -| t.cpu_ns);
    }

    fn turnOf(t: *const Trail, from_ns: u64, turn_ns: u64, now: [2]u64, cpu_ns: u64) Turn {
        var turn: Turn = .{ .began_us = (from_ns -| turn_ns) / us, .cpu_us = cpu_ns / us };
        for (&turn.image, now, t.before) |*spent, at, was| spent.* = (at -| was) / us;
        if (t.turn[0] == turn_ns) turn.wait = .{
            (t.queued[1] -| t.queued[0]) / us,
            (t.turn[2] -| t.turn[1]) / us,
            (from_ns -| t.turn[2]) / us,
        };
        const p = &units.parts;
        if (p.due_ns != 0) turn.took, turn.read, turn.waits = .{ p.took, p.read, p.waits };
        if (p.due_ns != 0 and turn.cpu_us > slow_cpu_us) turn.laid = p.laid;
        return turn;
    }

    pub fn tellTap(t: *const Trail, tap_ns: u64, marks: [3]u64, idle: [2]u64, glyphs: u64) void {
        const now_ns = units.clock(.MONOTONIC);
        if (now_ns -| tap_ns <= tap_late_ns) return;
        const line = "tap at {d} ns: frame {d}, paint {d}, sent {d}, present {d} us after it, " ++
            "idle work {d} us, ended {d} us before it, cpu {d}, glyphs {d} us, " ++
            "{d} pages read, {d} sleeps, {d} times put off the CPU{f}";
        const use: Use = .now();
        const cpu_ns = use.cpu_ns -| t.use.cpu_ns;
        std.log.scoped(.app).info(line, .{
            tap_ns,
            (marks[0] -| tap_ns) / us,
            (marks[1] -| tap_ns) / us,
            (marks[2] -| tap_ns) / us,
            (now_ns -| tap_ns) / us,
            (idle[1] -| idle[0]) / us,
            (tap_ns -| idle[1]) / us,
            cpu_ns / us,
            glyphs / us,
            use.read -| t.use.read,
            use.turns[0] -| t.use.turns[0],
            use.turns[1] -| t.use.turns[1],
            t.turnOf(tap_ns, t.turns[0], .{ t.use.cpu_ns, tap_ns }, cpu_ns),
        });
    }
};

pub const Hover = struct {
    at_ns: u64 = 0,
    marks: [3]u64 = @splat(0),
    sent_ms: u32 = 0,
    before_ns: u64 = 0,
    idle: [2]u64 = @splat(0),
    turn: Turn = .{},

    fn late(h: *const Hover) bool {
        const slow = h.marks[2] -| h.at_ns > hover_late_ns;
        const worked = h.turn.cpu_us > slow_cpu_us;
        return slow or worked or (h.sent_ms > 2 and h.sent_ms <= 100);
    }

    pub fn tell(h: *Hover, callback_ns: u64) void {
        const from_ns = h.at_ns;
        if (from_ns == 0) return;
        defer h.at_ns = 0;
        const shown = callback_ns > h.marks[2];
        const quick = callback_ns == 0 or (shown and callback_ns -| from_ns <= 4000 * us);
        if (!h.late() and quick) return;
        const line = "hover at {d} ns: frame start {d}, present {d} us after the move, " ++
            "sent {d} ms ago, paint {d}, frame callback {d} us after it (0: none yet), " ++
            "callback before it {d} us earlier, idle work {d} us, ended {d} us before it, " ++
            "{d} us of CPU from its event to the image{f}";
        std.log.scoped(.app).info(line, .{
            from_ns,
            (h.marks[0] -| from_ns) / us,
            (h.marks[2] -| from_ns) / us,
            h.sent_ms,
            (h.marks[1] -| from_ns) / us,
            if (shown) (callback_ns - from_ns) / us else 0,
            (from_ns -| h.before_ns) / us,
            (h.idle[1] -| h.idle[0]) / us,
            (from_ns -| h.idle[1]) / us,
            h.turn.cpu_us,
            h.turn,
        });
    }
};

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

    pub fn format(o: Owners, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const told = .{
            .{ "layout", o.layout_bytes },
            .{ "scene lists", o.scene_lists },
            .{ "boxes", o.boxes },
            .{ "glyph lists", o.glyph_lists },
            .{ "arenas", o.arenas },
            .{ "decoded", o.decoded },
            .{ "freetype", o.freetype },
            .{ "vulkan", o.vulkan },
        };
        inline for (told, 0..) |part, at| {
            if (at != 0) try w.writeAll(", ");
            try w.print("{s} {d}", .{ part[0], part[1] / 1024 });
        }
    }
};

pub fn writeOwners(w: *std.Io.Writer, heap: units.Heap, kit: Owners) std.Io.Writer.Error!void {
    try units.writeFields(w, heap);
    try units.writeFields(w, kit);
    for (&units.notes) |*slot| if (slot.load(.acquire)) |told| {
        for (told.names, &told.bytes) |name, *bytes| {
            if (name.len != 0) try w.print("\t{s}={d}", .{ name, bytes.load(.monotonic) });
        }
    };
    try w.writeByte('\n');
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

test "a late input line names the part that waited while the pages were read" {
    var parts: units.Parts = .{ .seen = 5 };
    parts.start(units.clock(.MONOTONIC) -| std.time.ns_per_s, 1);
    parts.phase = .layout;
    parts.saw(7);
    parts.phase = .paint;
    parts.saw(7);
    parts.lay(.{ .scene = 16, .why = .moved });
    var buffer: [512]u8 = undefined;
    var turn: Turn = .{ .began_us = 40, .read = parts.read, .laid = parts.laid };
    turn.wait = .{ 2900, 3100, 12 };
    const told = try std.mem.print(&buffer, "{f}", .{turn});
    const start = "; turn began 40 us before it, 2900 us queued for a CPU since the input " ++
        "before, the last turn over 500 us took 3100 us and ended 12 us before it, ";
    try std.testing.expect(std.mem.startsWith(u8, told, start));
    const end = "since the last image, layout 0 us 2 read, part 16 laid out: moved";
    try std.testing.expect(std.mem.endsWith(u8, told, end));
}

test "a late input line names a step of the paint that took 1 ms or more, and no shorter one" {
    var parts: units.Parts = .{};
    const from_ns = units.clock(.MONOTONIC) -| 2 * std.time.ns_per_ms;
    try std.testing.expectEqual(from_ns, parts.wait(from_ns, .nodes, 22));
    try std.testing.expectEqual(.none, parts.waits[0].at);
    parts.start(from_ns, 1);
    _ = parts.wait(std.math.maxInt(u64), .ends, 0);
    try std.testing.expectEqual(.none, parts.waits[0].at);
    try std.testing.expect(parts.wait(from_ns, .nodes, 22) > from_ns);
    try std.testing.expect(parts.waits[0].took_us >= 2000);
    parts.waits[0].took_us, parts.waits[0].since = .{ 131752, .{ 560, 1, 2, 3 } };
    var buffer: [512]u8 = undefined;
    const told = try std.mem.print(&buffer, "{f}", .{Turn{ .waits = parts.waits }});
    const end = ", nodes of part 22 took 131752 us, since the paint began 560 us of CPU, " ++
        "1 pages in, 2 sleeps, 3 blocks read";
    try std.testing.expect(std.mem.endsWith(u8, told, end));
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
    w = .fixed(&buffer);
    try w.print("{f}", .{Owners{ .layout_bytes = 2048, .boxes = 1023, .vulkan = 5 << 10 }});
    try std.testing.expectEqualStrings("layout 2, scene lists 0, boxes 0, glyph lists 0, " ++
        "arenas 0, decoded 0, freetype 0, vulkan 5", w.buffered());
}
