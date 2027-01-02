// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const android = @import("android.zig");

const Env = android.Env;
const Value = android.Value;
const jni = android.jni;

const text_type = "Ljava/lang/String;";
const show_type = "(" ++ text_type ++ text_type ++ text_type ++ text_type ++ "IJJJF)V";
const natives = [_]android.Native{
    .{ .name = "command", .signature = "(JJ)V", .function = @ptrCast(&onCommand) },
    .{ .name = "heard", .signature = "(I)V", .function = @ptrCast(&onHeard) },
};

const CallBoolean = *const fn (Env, ?*anyopaque, ?*anyopaque, [*]const Value) callconv(.c) u8;
const Target = struct {
    vm: android.Vm,
    class: *anyopaque,
    method: *anyopaque,
    claim: *anyopaque,
    output: *anyopaque,
    exact: *anyopaque,
};

var target: ?Target = null;
pub var command: ?*const fn (i64, i64) void = null;
pub var heard: ?*const fn (i32) void = null;

pub fn adopt(env: Env, activity: *android.Activity, kit: *anyopaque) void {
    if (target != null) return;
    const vm: android.Vm = @ptrCast(@alignCast(activity.vm orelse return));
    const find = jni(env, 33, android.Method);
    const give = find(env, kit, "media", "()Ljava/lang/Class;") orelse return;
    const object = activity.clazz orelse return;
    const local = jni(env, 36, android.Make)(env, object, give, &[_]Value{}) orelse return;
    const named = jni(env, 113, android.Method);
    const method = named(env, local, "show", show_type) orelse return;
    const claim = named(env, local, "focus", "(Z)Z") orelse return;
    const heads = named(env, local, "output", "()[B") orelse return;
    const fits = named(env, local, "exact", "(III)Z") orelse return;
    if (jni(env, 215, android.Register)(env, local, &natives, natives.len) != 0) return;
    const class = jni(env, 21, android.Object)(env, local) orelse return;
    target = .{
        .vm = vm,
        .class = class,
        .method = method,
        .claim = claim,
        .output = heads,
        .exact = fits,
    };
}

fn enter(known: Target) ?Env {
    var attached: ?Env = null;
    const status = android.invoke(known.vm, 4, android.Attach)(known.vm, &attached, null);
    return if (status == 0) attached else null;
}

fn leave(known: Target, env: Env) void {
    if (jni(env, 228, android.Check)(env) != 0) {
        jni(env, 16, android.Clear)(env);
        jni(env, 17, android.Clear)(env);
    }
    _ = android.invoke(known.vm, 5, android.Detach)(known.vm);
}

fn asks(known: Target, method: *anyopaque, asked: []const Value) bool {
    const env = enter(known) orelse return false;
    defer leave(known, env);
    return jni(env, 119, CallBoolean)(env, known.class, method, asked.ptr) != 0;
}

pub fn focus(on: bool) bool {
    const known = target orelse return true;
    return asks(known, known.claim, &.{.{ .i = @intFromBool(on) }});
}

pub fn exact(form: [3]u32) bool {
    const known = target orelse return false;
    var asked: [form.len]Value = undefined;
    for (form, &asked) |number, *value| value.* = .{ .i = @intCast(number) };
    return asks(known, known.exact, &asked);
}

pub fn output(room: []u8) []const u8 {
    const known = target orelse return "";
    const env = enter(known) orelse return "";
    defer leave(known, env);
    const call = jni(env, 116, android.Make);
    const text = call(env, known.class, known.output, &[_]Value{}) orelse return "";
    const length = jni(env, 171, android.Length)(env, text);
    if (length < 0 or length > room.len) return "";
    jni(env, 200, android.Bytes)(env, text, 0, length, room.ptr);
    return room[0..@intCast(length)];
}

pub fn show(texts: [4][]const u8, state: i32, actions: i64, times: [2]i64, rate: f32) void {
    const known = target orelse return;
    var arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);
    defer arena.deinit();
    const env = enter(known) orelse return;
    defer leave(known, env);
    var values: [9]Value = undefined;
    for (texts, values[0..4]) |text, *value| {
        const units = std.unicode.utf8ToUtf16LeAlloc(arena.allocator(), text) catch return;
        const string = jni(env, 163, android.NewString)(env, units.ptr, @intCast(units.len));
        value.* = .{ .l = string orelse return };
    }
    values[4] = .{ .i = state };
    values[5] = .{ .j = actions };
    values[6] = .{ .j = times[0] };
    values[7] = .{ .j = times[1] };
    values[8] = .{ .f = rate };
    jni(env, 143, android.CallVoid)(env, known.class, known.method, &values);
}

fn onHeard(_: Env, _: ?*anyopaque, change: i32) callconv(.c) void {
    if (heard) |tell| tell(change);
}

fn onCommand(_: Env, _: ?*anyopaque, action: i64, position: i64) callconv(.c) void {
    if (command) |send| send(action, position);
}
