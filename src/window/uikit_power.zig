// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const objc = @import("objc");
const power = @import("power.zig");

const Id = objc.Id;
const send = objc.send;
const classOf = objc.classOf;
const network = "/System/Library/Frameworks/Network.framework/Network";
const handler = "v16@?0@8";
const unplugged = 1;
const serious = 2;
const unsatisfied = 2;
const log = std.log.scoped(.power);

extern "c" var _dispatch_main_q: u8;

const Names = struct {
    NSProcessInfoPowerStateDidChangeNotification: *const Id,
    NSProcessInfoThermalStateDidChangeNotification: *const Id,
    UIDeviceBatteryStateDidChangeNotification: *const Id,
};
const Paths = struct {
    nw_path_monitor_create: *const fn () callconv(.c) Id,
    nw_path_monitor_set_queue: *const fn (Id, *anyopaque) callconv(.c) void,
    nw_path_monitor_set_update_handler: *const fn (Id, Id) callconv(.c) void,
    nw_path_monitor_start: *const fn (Id) callconv(.c) void,
    nw_path_get_status: *const fn (Id) callconv(.c) c_uint,
    nw_path_is_expensive: *const fn (Id) callconv(.c) u8,
    nw_path_is_constrained: *const fn (Id) callconv(.c) u8,
};

var paths: ?Paths = null;

pub fn watch(uikit: []const u8) void {
    const device = send(Id, classOf("UIDevice"), "currentDevice", .{});
    send(void, device, "setBatteryMonitoringEnabled:", .{@as(u8, 1)});
    read(null, null);
    const center = send(Id, classOf("NSNotificationCenter"), "defaultCenter", .{});
    const queue = send(Id, classOf("NSOperationQueue"), "mainQueue", .{});
    const observe = "addObserverForName:object:queue:usingBlock:";
    var library = std.DynLib.open(uikit) catch return;
    const names = objc.bind(Names, &library) orelse return log.err("no system notices", .{});
    inline for (@typeInfo(Names).@"struct".field_names) |name| {
        const block = objc.block(&read, handler);
        _ = send(Id, center, observe, .{ @field(names, name).*, objc.nothing, queue, block });
    }
    var system = std.DynLib.open(network) catch return;
    paths = objc.bind(Paths, &system);
    const api = paths orelse return log.err("no network state", .{});
    const monitor = api.nw_path_monitor_create() orelse return;
    api.nw_path_monitor_set_queue(monitor, &_dispatch_main_q);
    api.nw_path_monitor_set_update_handler(monitor, objc.block(&moved, handler));
    api.nw_path_monitor_start(monitor);
}

fn read(_: Id, _: Id) callconv(.c) void {
    const info = send(Id, classOf("NSProcessInfo"), "processInfo", .{});
    const device = send(Id, classOf("UIDevice"), "currentDevice", .{});
    const charge = send(isize, device, "batteryState", .{});
    power.tell(.saver, send(u8, info, "isLowPowerModeEnabled", .{}) != 0);
    power.tell(.hot, send(isize, info, "thermalState", .{}) >= serious);
    if (charge != 0) power.tell(.battery, charge == unplugged);
}

fn moved(_: Id, path: Id) callconv(.c) void {
    const api = paths orelse return;
    const expensive = api.nw_path_is_expensive(path) != 0;
    power.tell(.metered, expensive or api.nw_path_is_constrained(path) != 0);
    power.tell(.offline, api.nw_path_get_status(path) == unsatisfied);
}
