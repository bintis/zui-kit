// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const objc = @import("objc");
const api = @import("window.zig");
const world = @import("world.zig");
const units = @import("../units.zig");
const apple_text = @import("apple_text.zig");
const input = @import("uikit_input.zig");
const handover = @import("handover.zig");
const files = @import("uikit_files.zig");
const log = std.log.scoped(.uikit);

const Id = objc.Id;
const Sel = objc.Sel;
const Point = objc.Point;
const Rect = objc.Rect;
const Range = apple_text.Range;
const send = objc.send;
const classOf = objc.classOf;
const string = objc.string;
const utf8 = objc.utf8;

const uikit = "/System/Library/Frameworks/UIKit.framework/UIKit";
const range_sig = "{_NSRange=QQ}";
const rect_sig = "{CGRect={CGPoint=dd}{CGSize=dd}}";
const point_sig = "{CGPoint=dd}";
const return_usage = 40;
const backspace_usage = 42;

const Flag = *const fn () callconv(.c) u8;
const Clock = *const fn () callconv(.c) f64;
const Work = *const fn (?*anyopaque) callconv(.c) void;
const Note = struct { event: api.Event, text: Id = null };
const note_limit = 256;
const began: isize = 0;

extern "c" var _dispatch_main_q: u8;
extern "c" fn dispatch_async_f(queue: *anyopaque, context: ?*anyopaque, work: Work) void;
extern "c" fn pthread_main_np() c_int;

const Shared = struct {
    rt: *const objc.Runtime,
    view_offset: usize,
    position_offset: usize,
    range_offset: usize,
    reduce_motion: ?Flag,
    media_time: Clock,
    modes: Id,
    window: ?*Window = null,
    scene: Id = null,
};

var shared: ?Shared = null;

const Start = struct { context: *anyopaque, run: *const fn (*anyopaque) u8 };

var start: ?Start = null;

const view_methods = .{
    .{ "layoutSubviews", &layout, "v@:" },
    .{ "zuiRefresh:", &refreshed, "v@:@" },
    .{ "safeAreaInsetsDidChange", &insetsChanged, "v@:" },
    .{ "traitCollectionDidChange:", &traitsChanged, "v@:@" },
    .{ "touchesBegan:withEvent:", &touchesBegan, "v@:@@" },
    .{ "touchesMoved:withEvent:", &touchesMoved, "v@:@@" },
    .{ "touchesEnded:withEvent:", &touchesEnded, "v@:@@" },
    .{ "touchesCancelled:withEvent:", &touchesCancelled, "v@:@@" },
    .{ "pressesBegan:withEvent:", &pressesBegan, "v@:@@" },
    .{ "pressesEnded:withEvent:", &pressesEnded, "v@:@@" },
    .{ "canBecomeFirstResponder", &yes, "c@:" },
    .{ "hasText", &hasText, "c@:" },
    .{ "insertText:", &insertText, "v@:@" },
    .{ "deleteBackward", &deleteBackward, "v@:" },
    .{ "keyboardType", &keyboardType, "q@:" },
    .{ "returnKeyType", &returnKeyType, "q@:" },
    .{ "textInRange:", &textInRange, "@@:@" },
    .{ "replaceRange:withText:", &replaceRange, "v@:@@" },
    .{ "selectedTextRange", &selectedTextRange, "@@:" },
    .{ "setSelectedTextRange:", &ignore, "v@:@" },
    .{ "markedTextRange", &markedTextRange, "@@:" },
    .{ "markedTextStyle", &nothing, "@@:" },
    .{ "setMarkedTextStyle:", &ignore, "v@:@" },
    .{ "setMarkedText:selectedRange:", &setMarkedText, "v@:@" ++ range_sig },
    .{ "unmarkText", &unmarkText, "v@:" },
    .{ "beginningOfDocument", &beginning, "@@:" },
    .{ "endOfDocument", &ending, "@@:" },
    .{ "textRangeFromPosition:toPosition:", &rangeBetween, "@@:@@" },
    .{ "positionFromPosition:offset:", &positionOffset, "@@:@q" },
    .{ "positionFromPosition:inDirection:offset:", &positionDirection, "@@:@qq" },
    .{ "comparePosition:toPosition:", &compare, "q@:@@" },
    .{ "offsetFromPosition:toPosition:", &distance, "q@:@@" },
    .{ "inputDelegate", &inputDelegate, "@@:" },
    .{ "setInputDelegate:", &setInputDelegate, "v@:@" },
    .{ "tokenizer", &tokenizer, "@@:" },
    .{ "positionWithinRange:farthestInDirection:", &farthest, "@@:@q" },
    .{ "characterRangeByExtendingPosition:inDirection:", &extend, "@@:@q" },
    .{ "baseWritingDirectionForPosition:inDirection:", &writingDirection, "q@:@q" },
    .{ "setBaseWritingDirection:forRange:", &setWritingDirection, "v@:q@" },
    .{ "firstRectForRange:", &caretFor, rect_sig ++ "@:@" },
    .{ "caretRectForPosition:", &caretFor, rect_sig ++ "@:@" },
    .{ "selectionRectsForRange:", &selectionRects, "@@:@" },
    .{ "closestPositionToPoint:", &closest, "@@:" ++ point_sig },
    .{ "closestPositionToPoint:withinRange:", &closestWithin, "@@:" ++ point_sig ++ "@" },
    .{ "characterRangeAtPoint:", &rangeAtPoint, "@@:" ++ point_sig },
    .{ "documentPicker:didPickDocumentsAtURLs:", &files.picked, "v@:@@" },
    .{ "documentPickerWasCancelled:", &files.cancelled, "v@:@" },
};

const range_methods = .{
    .{ "start", &rangeStart, "@@:" },
    .{ "end", &rangeEnd, "@@:" },
    .{ "isEmpty", &rangeEmpty, "c@:" },
};

const delegate_methods = .{
    .{ "application:didFinishLaunchingWithOptions:", &launched, "c@:@@" },
    .{ "application:configurationForConnectingSceneSession:options:", &configure, "@@:@@@" },
    .{ "applicationDidReceiveMemoryWarning:", &warned, "v@:@" },
    .{ "keyboardChanged:", &keyboardChanged, "v@:@" },
};

const scene_methods = .{
    .{ "scene:willConnectToSession:options:", &connected, "v@:@@@" },
    .{ "sceneDidDisconnect:", &disconnected, "v@:@" },
    .{ "sceneDidEnterBackground:", &backgrounded, "v@:@" },
    .{ "sceneWillEnterForeground:", &foregrounded, "v@:@" },
    .{ "sceneDidBecomeActive:", &activated, "v@:@" },
    .{ "zuiStart", &started, "v@:" },
};

fn load() error{Unavailable}!*Shared {
    if (shared) |*s| return s;
    const rt = try objc.load();
    const view_offset = try objc.subclass("UIView", "ZuiView", view_methods);
    const position_offset = try objc.subclass("UITextPosition", "ZuiTextPosition", .{});
    const range_offset = try objc.subclass("UITextRange", "ZuiTextRange", range_methods);
    _ = try objc.subclass("UIResponder", "ZuiAppDelegate", delegate_methods);
    _ = try objc.subclass("UIResponder", "ZuiSceneDelegate", scene_methods);
    const picks = "UIDocumentPickerDelegate";
    objc.adopt("ZuiView", &.{ "UIKeyInput", "UITextInput", "UITextInputTraits", picks });
    objc.adopt("ZuiAppDelegate", &.{"UIApplicationDelegate"});
    objc.adopt("ZuiSceneDelegate", &.{ "UIWindowSceneDelegate", "UISceneDelegate" });
    const layer_sel = rt.sel_registerName("layerClass");
    const meta = rt.objc_getMetaClass("ZuiView");
    _ = rt.class_addMethod(meta, layer_sel, @ptrCast(&layerClass), "#@:");
    var library = std.DynLib.open(uikit) catch return error.Unavailable;
    var core = std.DynLib.open(objc.foundation) catch return error.Unavailable;
    var quartz = std.DynLib.open(objc.quartz_core) catch return error.Unavailable;
    const modes = core.lookup(*const Id, "kCFRunLoopCommonModes") orelse return error.Unavailable;
    shared = .{
        .rt = rt,
        .view_offset = view_offset,
        .position_offset = position_offset,
        .range_offset = range_offset,
        .reduce_motion = library.lookup(Flag, "UIAccessibilityIsReduceMotionEnabled"),
        .media_time = quartz.lookup(Clock, "CACurrentMediaTime") orelse return error.Unavailable,
        .modes = modes.*,
    };
    return &shared.?;
}

pub fn launch(context: anytype, comptime run: fn (@TypeOf(context)) u8) noreturn {
    const Wrap = struct {
        fn call(raw: *anyopaque) u8 {
            return run(@ptrCast(@alignCast(raw)));
        }
    };
    start = .{ .context = context, .run = &Wrap.call };
    _ = load() catch std.process.exit(2);
    var library = std.DynLib.open(uikit) catch std.process.exit(2);
    const Main = *const fn (c_int, [*]const ?[*:0]const u8, Id, Id) callconv(.c) c_int;
    const main = library.lookup(Main, "UIApplicationMain") orelse std.process.exit(2);
    const argv = [_:null]?[*:0]const u8{"zui"};
    const status = main(1, &argv, null, string("ZuiAppDelegate"));
    std.process.exit(@truncate(@as(c_uint, @bitCast(status))));
}

fn owner(view: Id) ?*Window {
    const s = shared orelse return null;
    if (view == null) return null;
    return objc.slot(Window, view, s.view_offset).*;
}

pub fn current() ?*Window {
    const s = shared orelse return null;
    return s.window;
}

fn cell(object: Id, offset: usize) *usize {
    return @ptrFromInt(@intFromPtr(object.?) + offset);
}

fn make(class: [*:0]const u8, offset: usize, value: usize) Id {
    const made = send(Id, send(Id, classOf(class), "alloc", .{}), "init", .{});
    if (made == null) return null;
    cell(made, offset).* = value;
    return send(Id, made, "autorelease", .{});
}

fn position(offset: usize) Id {
    return make("ZuiTextPosition", shared.?.position_offset, offset);
}

fn range(from: usize, to: usize) Id {
    const packed_span = input.pack(@min(from, to), @max(from, to));
    return make("ZuiTextRange", shared.?.range_offset, packed_span);
}

fn at(pos: Id) usize {
    if (pos == null) return 0;
    return cell(pos, shared.?.position_offset).*;
}

fn span(value: Id) [2]usize {
    if (value == null) return .{ 0, 0 };
    return input.unpack(cell(value, shared.?.range_offset).*);
}

fn autoreleased(text: []const u8) Id {
    return send(Id, string(text), "autorelease", .{});
}

fn rectOf(r: Rect) units.Rect {
    return .{
        .x = @floatCast(r.origin.x),
        .y = @floatCast(r.origin.y),
        .w = @floatCast(r.size.x),
        .h = @floatCast(r.size.y),
    };
}

fn document(w: *const Window) []const u8 {
    return if (w.text_input) |ti| ti.text else "";
}

fn length(text: []const u8) usize {
    return apple_text.utf8ToUtf16(text, text.len);
}

fn cursorOf(w: *const Window) usize {
    const ti = w.text_input orelse return 0;
    return apple_text.utf8ToUtf16(ti.text, ti.cursor);
}

pub const Window = struct {
    gpa: std.mem.Allocator,
    events: loop.EventLoop,
    sink: api.Sink,
    shared: *Shared,
    window: Id,
    controller: Id,
    view: Id,
    layer: Id,
    timer: ?loop.Timer = null,
    frames: units.FrameGate = .{},
    draw_now: bool = false,
    turning: bool = false,
    link: Id = null,
    ticking: std.atomic.Value(bool) = .init(false),
    period_ns: std.atomic.Value(u64) = .init(std.time.ns_per_s / 60),
    vsync: std.atomic.Value(u64) = .init(0),
    cb_ns: std.atomic.Value(u64) = .init(0),
    in_ns: std.atomic.Value(u64) = .init(0),
    cpu: units.ThreadCpu = .{},
    cb_cpu: std.atomic.Value(u64) = .init(0),
    shown: bool = false,
    background: bool = false,
    pressing: bool = false,
    blur_asked: bool = false,
    blur_offered: bool = false,
    logical: [2]u32 = .{ 1, 1 },
    device: api.DeviceKind = .desktop,
    factor: f32 = 1,
    text_input: ?api.TextInput = null,
    text_data: Id = null,
    current_appearance: api.Appearance = .{},
    marked: Id = null,
    marked_loc: usize = 0,
    notes: handover.Ring(Note, note_limit) = .{},
    wake: ?*loop.Waker = null,
    watcher: loop.Watcher = .{},
    inside: bool = false,
    live: bool = true,
    clip: Id = null,
    contacts: input.Contacts = .{},
    input_delegate: Id = null,
    text_tokenizer: Id = null,

    pub const Cursor = world.part.Cursor;
    pub const makeCursor = world.part.makeCursor;
    pub const setCursorImage = world.part.setCursorImage;
    pub const freeCursor = world.part.freeCursor;
    pub const confine = world.part.confine;

    pub fn open(
        gpa: std.mem.Allocator,
        events: loop.EventLoop,
        options: api.Options,
        sink: api.Sink,
    ) api.Error!*Window {
        if (pthread_main_np() == 0) {
            _ = std.c.pthread_set_qos_class_self_np(.USER_INTERACTIVE, 0);
            const made = try onMain(open, .{ gpa, events, options, sink });
            made.cpu.adopt();
            return made;
        }
        const s = load() catch return failed("load");
        const pool = s.rt.objc_autoreleasePoolPush();
        defer s.rt.objc_autoreleasePoolPop(pool);
        const w = try gpa.create(Window);
        errdefer gpa.destroy(w);
        const scene = s.scene orelse return failed("scene");
        const window_made = send(Id, classOf("UIWindow"), "alloc", .{});
        const window = send(Id, window_made, "initWithWindowScene:", .{scene});
        const bounds = objc.rect(window, "bounds");
        const controller_made = send(Id, classOf("UIViewController"), "alloc", .{});
        const controller = send(Id, controller_made, "init", .{});
        const view_made = send(Id, classOf("ZuiView"), "alloc", .{});
        const view = send(Id, view_made, "initWithFrame:", .{bounds});
        if (window == null) return failed("UIWindow");
        if (controller == null) return failed("UIViewController");
        if (view == null) return failed("ZuiView");
        w.* = .{
            .gpa = gpa,
            .events = events,
            .sink = sink,
            .shared = s,
            .window = window,
            .controller = controller,
            .view = view,
            .layer = send(Id, view, "layer", .{}),
        };
        objc.slot(Window, view, s.view_offset).* = w;
        errdefer w.release();
        const screen = send(Id, classOf("UIScreen"), "mainScreen", .{});
        const fps = send(isize, screen, "maximumFramesPerSecond", .{});
        if (fps > 0) w.period_ns.raw = std.time.ns_per_s / @as(u64, @intCast(fps));
        w.timer = events.addTimer(.init(w, frameReady)) catch return failed("timer");
        w.wake = loop.Waker.create(gpa) catch return failed("waker");
        const cb = loop.SourceCallback.init(w, ready);
        events.watch(&w.watcher, w.wake.?.fd, .read, cb) catch return failed("watch");
        const tick = s.rt.sel_registerName("zuiRefresh:");
        const link_class = classOf("CADisplayLink");
        w.link = send(Id, link_class, "displayLinkWithTarget:selector:", .{ view, tick });
        send(void, w.link, "setPaused:", .{@as(u8, 1)});
        const Rates = extern struct { min: f32, max: f32, preferred: f32 };
        const rates: Rates = .{ .min = 80, .max = 120, .preferred = 120 };
        if (fps >= 120) send(void, w.link, "setPreferredFrameRateRange:", .{rates});
        const run_loop = send(Id, classOf("NSRunLoop"), "mainRunLoop", .{});
        send(void, w.link, "addToRunLoop:forMode:", .{ run_loop, s.modes });
        send(void, view, "setMultipleTouchEnabled:", .{@as(u8, 1)});
        send(void, w.layer, "setOpaque:", .{@as(u8, 1)});
        send(void, controller, "setView:", .{view});
        send(void, window, "setRootViewController:", .{controller});
        w.current_appearance = w.detect();
        send(void, window, "makeKeyAndVisible", .{});
        s.window = w;
        w.requestFrame(0);
        return w;
    }

    fn release(w: *Window) void {
        if (w.timer) |t| w.events.removeTimer(t);
        w.events.unwatch(&w.watcher);
        if (w.wake) |waker| waker.release();
        if (w.text_data != null) send(void, w.text_data, "release", .{});
        while (w.notes.pop()) |note| drop(note);
        if (w.marked != null) send(void, w.marked, "release", .{});
        if (w.clip != null) send(void, w.clip, "release", .{});
        if (w.link != null) send(void, w.link, "invalidate", .{});
        objc.slot(Window, w.view, w.shared.view_offset).* = null;
        if (w.shared.window) |active| {
            if (active == w) w.shared.window = null;
        }
        if (w.text_tokenizer != null) send(void, w.text_tokenizer, "release", .{});
        send(void, w.window, "setHidden:", .{@as(u8, 1)});
        send(void, w.window, "setRootViewController:", .{@as(Id, null)});
        send(void, w.view, "release", .{});
        send(void, w.controller, "release", .{});
        send(void, w.window, "release", .{});
    }

    pub fn close(w: *Window) void {
        if (w.inside) {
            w.live = false;
            return;
        }
        if (pthread_main_np() == 0) return onMain(close, .{w});
        w.release();
        w.gpa.destroy(w);
    }

    pub fn size(w: *const Window) api.Size {
        return .{
            .width = w.logical[0],
            .height = w.logical[1],
            .scale = w.factor,
            .device = w.device,
        };
    }

    pub fn surface(w: *Window) api.Surface {
        return .{ .connection = w.view.?, .window = w.layer.? };
    }

    pub fn requestFrame(w: *Window, delay_ms: u64) void {
        w.turning = false;
        if (w.background) return;
        const wait_ms = if (w.draw_now) 0 else delay_ms;
        const asks = w.frames.request(wait_ms) or (w.draw_now and w.frames.blank);
        if (asks) w.events.arm(w.timer.?, wait_ms);
    }

    pub fn periodNs(w: *const Window) u64 {
        return w.period_ns.load(.acquire);
    }

    pub fn presented(w: *Window, drawn: bool) void {
        w.frames.presented(drawn);
    }

    pub fn setPresentation(_: *Window, _: api.Presentation) void {}

    pub fn blurBehind(w: *Window, on: bool) bool {
        w.blur_asked = on;
        w.blur_offered = false;
        return false;
    }

    pub fn resize(_: *Window, _: u32, _: u32) void {}

    pub fn minimize(_: *Window) void {}

    pub fn hide(_: *Window) void {}

    pub fn show(_: *Window) void {}

    pub fn toggleMaximize(_: *Window) void {}

    pub fn startMove(_: *Window) void {}

    pub fn activate(_: *Window, _: ?[]const u8) void {}

    pub fn setCursor(_: *Window, _: api.CursorShape) void {}

    pub fn applyCursor(_: *Window) void {}

    pub fn setMinSize(_: *Window, _: u32, _: u32) void {}

    pub fn setMaximizeRect(_: *Window, _: ?[4]f32, _: bool) void {}

    pub fn requestPaste(w: *Window) void {
        if (pthread_main_np() == 0) return onMain(requestPaste, .{w});
        const pool = w.shared.rt.objc_autoreleasePoolPush();
        defer w.shared.rt.objc_autoreleasePoolPop(pool);
        const board = send(Id, classOf("UIPasteboard"), "generalPasteboard", .{});
        w.emit(.{ .paste = utf8(send(Id, board, "string", .{})) });
    }

    pub fn setClipboard(w: *Window, text: []const u8) void {
        if (pthread_main_np() == 0) return onMain(setClipboard, .{ w, text });
        const pool = w.shared.rt.objc_autoreleasePoolPush();
        defer w.shared.rt.objc_autoreleasePoolPop(pool);
        const board = send(Id, classOf("UIPasteboard"), "generalPasteboard", .{});
        const value = string(text);
        defer send(void, value, "release", .{});
        send(void, board, "setString:", .{value});
    }

    pub fn readClipboardImage(w: *Window, arena: std.mem.Allocator) ?api.ClipboardImage {
        if (pthread_main_np() == 0) return onMain(readClipboardImage, .{ w, arena });
        const pool = w.shared.rt.objc_autoreleasePoolPush();
        defer w.shared.rt.objc_autoreleasePoolPop(pool);
        const board = send(Id, classOf("UIPasteboard"), "generalPasteboard", .{}) orelse
            return null;
        const kind = string("public.png");
        defer send(void, kind, "release", .{});
        const data = send(Id, board, "dataForPasteboardType:", .{kind}) orelse return null;
        const len = send(usize, data, "length", .{});
        if (len == 0) return null;
        const bytes = send(?[*]const u8, data, "bytes", .{}) orelse return null;
        if (w.clip != null) send(void, w.clip, "release", .{});
        w.clip = send(Id, data, "retain", .{});
        return .{ .png = bytes[0..len] };
    }

    pub fn writeClipboardImage(w: *Window, img: api.ClipboardImage) bool {
        if (pthread_main_np() == 0) return onMain(writeClipboardImage, .{ w, img });
        if (img.png.len == 0) return false;
        const pool = w.shared.rt.objc_autoreleasePoolPush();
        defer w.shared.rt.objc_autoreleasePoolPop(pool);
        const board = send(Id, classOf("UIPasteboard"), "generalPasteboard", .{}) orelse
            return false;
        const kind = string("public.png");
        defer send(void, kind, "release", .{});
        const sel = "dataWithBytes:length:";
        const data = send(Id, classOf("NSData"), sel, .{ img.png.ptr, img.png.len }) orelse
            return false;
        send(void, board, "setData:forPasteboardType:", .{ data, kind });
        return true;
    }

    pub fn setTextInput(w: *Window, state: ?api.TextInput) void {
        if (pthread_main_np() == 0) return onMain(setTextInput, .{ w, state });
        if (state == null and w.text_input != null) w.discard();
        const kind_changed = if (w.text_input) |old|
            state == null or old.kind != state.?.kind
        else
            true;
        w.notify("textWillChange:");
        w.text_input = w.own(state);
        w.notify("textDidChange:");
        if (state == null) {
            _ = send(u8, w.view, "resignFirstResponder", .{});
            return;
        }
        if (send(u8, w.view, "isFirstResponder", .{}) == 0) {
            _ = send(u8, w.view, "becomeFirstResponder", .{});
            return;
        }
        if (kind_changed) send(void, w.view, "reloadInputViews", .{});
    }

    fn own(w: *Window, state: ?api.TextInput) ?api.TextInput {
        if (w.text_data != null) send(void, w.text_data, "release", .{});
        w.text_data = null;
        var kept = state orelse return null;
        const made = send(Id, classOf("NSData"), "alloc", .{});
        const length_of = kept.text.len;
        const data = send(Id, made, "initWithBytes:length:", .{ kept.text.ptr, length_of }) orelse {
            log.err("text input failed at copy", .{});
            kept.text = "";
            return kept;
        };
        w.text_data = data;
        const bytes = send(?[*]const u8, data, "bytes", .{});
        kept.text = if (bytes) |b| b[0..length_of] else "";
        return kept;
    }

    pub fn appearance(w: *const Window) api.Appearance {
        return w.current_appearance;
    }

    pub fn refreshAppearance(w: *Window) void {
        if (pthread_main_np() == 0) return onMain(refreshAppearance, .{w});
        w.emit(.{ .appearance = w.detect() });
    }

    pub fn emit(w: *Window, event: api.Event) void {
        if (pthread_main_np() != 0) return w.post(event);
        w.deliver(event);
    }

    fn post(w: *Window, event: api.Event) void {
        var note: Note = .{ .event = event };
        const text = textOf(&note.event);
        if (text != null and text.?.*.len != 0) {
            note.text = string(text.?.*) orelse return log.err("hand-over failed at text", .{});
        }
        if (!w.notes.push(note)) {
            drop(note);
            return log.err("hand-over failed at queue", .{});
        }
        if (w.wake) |waker| waker.wake();
    }

    fn ready(w: *Window, readiness: loop.Readiness) void {
        w.frames.go_cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        if (readiness.readable) _ = w.wake.?.drain();
        const rt = w.shared.rt;
        const pool = rt.objc_autoreleasePoolPush();
        defer rt.objc_autoreleasePoolPop(pool);
        w.inside = true;
        while (w.live) {
            var note = w.notes.pop() orelse break;
            if (note.text != null) textOf(&note.event).?.* = utf8(note.text);
            w.deliver(note.event);
            drop(note);
        }
        if (w.live and w.vsync.load(.acquire) != 0) w.refresh(w.vsync.swap(0, .acquire));
        w.inside = false;
        if (!w.live) w.close();
    }

    fn deliver(w: *Window, event: api.Event) void {
        switch (event) {
            .resize => |next| {
                const line = "window: {d} logical units wide, scale {d}, device {t}\n";
                const moved = w.device != next.device or w.logical[0] != next.width;
                if (moved) std.debug.print(line, .{ next.width, next.scale, next.device });
                w.logical = .{ next.width, next.height };
                w.factor = next.scale;
                w.device = next.device;
                if (!w.shown) return;
            },
            .insets => if (!w.shown) return,
            .appearance => |next| {
                if (std.meta.eql(next, w.current_appearance)) return;
                w.current_appearance = next;
            },
            .lifecycle => |phase| switch (phase) {
                .background => {
                    w.background = true;
                    w.frames = .{};
                    w.sink.event(w.sink.context, event);
                    w.sink.event(w.sink.context, .{ .surface = null });
                    return send(void, w.layer, "setDrawableSize:", .{Point{ .x = 1, .y = 1 }});
                },
                .foreground => {
                    if (!w.background) return;
                    w.background = false;
                    w.sink.event(w.sink.context, .{ .surface = w.surface() });
                    w.sink.event(w.sink.context, event);
                    return w.requestFrame(0);
                },
                .memory_warning => {},
            },
            else => {},
        }
        w.sink.event(w.sink.context, event);
    }

    fn notify(w: *Window, name: [*:0]const u8) void {
        if (w.input_delegate == null or w.marked != null) return;
        send(void, w.input_delegate, name, .{w.view});
    }

    fn discard(w: *Window) void {
        if (w.marked == null) return;
        send(void, w.marked, "release", .{});
        w.marked = null;
        w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
    }

    fn detect(w: *const Window) api.Appearance {
        const traits = send(Id, w.view, "traitCollection", .{});
        if (traits == null) return .{};
        const motion = if (w.shared.reduce_motion) |flag| flag() != 0 else false;
        return .{
            .dark = send(isize, traits, "userInterfaceStyle", .{}) == 2,
            .reduce_motion = motion,
            .high_contrast = send(isize, traits, "accessibilityContrast", .{}) == 1,
        };
    }

    fn safeInsets(w: *const Window) [4]f32 {
        if (pthread_main_np() == 0) return onMain(safeInsets, .{w});
        return input.insets(send(input.EdgeInsets, w.view, "safeAreaInsets", .{}));
    }

    fn readSize(w: *Window) api.Size {
        if (pthread_main_np() == 0) return onMain(readSize, .{w});
        const bounds = objc.rect(w.view, "bounds");
        const screen = send(Id, classOf("UIScreen"), "mainScreen", .{});
        const factor = send(f64, screen, "scale", .{});
        const device = send(Id, classOf("UIDevice"), "currentDevice", .{});
        const idiom = send(isize, device, "userInterfaceIdiom", .{});
        const kind: api.DeviceKind = switch (idiom) { 0 => .phone, 1 => .tablet, else => .desktop };
        const least: @Vector(2, f64) = @splat(1);
        const points: @Vector(2, f64) = .{ bounds.size.x, bounds.size.y };
        const whole: @Vector(2, u32) = @intFromFloat(@max(least, @round(points)));
        send(void, w.view, "setContentScaleFactor:", .{factor});
        send(void, w.layer, "setContentsScale:", .{factor});
        const pixels: Point = .{ .x = bounds.size.x * factor, .y = bounds.size.y * factor };
        send(void, w.layer, "setDrawableSize:", .{pixels});
        const scale: f32 = @floatCast(factor);
        return .{ .width = whole[0], .height = whole[1], .scale = scale, .device = kind };
    }

    fn frameReady(w: *Window) void {
        w.frames.go_cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        w.refresh(null);
    }

    fn refresh(w: *Window, vsync_ns: ?u64) void {
        const now = w.events.now();
        const paced = w.link != null and !w.background and !w.frames.quiet(w.turning, now);
        const timed = vsync_ns == null;
        const period = w.periodNs();
        const step = w.frames.refresh(timed, paced, w.draw_now, vsync_ns orelse now, period);
        if (step == .idle) return w.ticking.store(false, .release);
        w.frames.cb_ns = w.cb_ns.load(.acquire);
        w.frames.in_ns = w.in_ns.load(.acquire);
        w.frames.cb_cpu_ns = w.cb_cpu.load(.acquire);
        w.draw_now, w.turning = .{ false, false };
        if (w.background) return;
        if (!w.shown) {
            w.shown = true;
            w.emit(.{ .resize = w.readSize() });
            w.emit(.{ .insets = w.safeInsets() });
        }
        const bound_ms = units.FrameGate.bound((std.time.ns_per_s + period / 2) / period);
        if (w.frames.pending) w.events.arm(w.timer.?, w.frames.wait(bound_ms));
        if (w.frames.pending and !w.ticking.swap(true, .acq_rel)) resumeLink(w.link);
        if (step == .draw) w.emit(.{ .frame = now });
    }

    fn tap(w: *Window, usage: u32) void {
        const sym = input.named(usage);
        inline for (.{ true, false }) |down| {
            w.emit(.{ .key = .{
                .sym = sym,
                .code = usage,
                .text = "",
                .down = down,
                .repeated = false,
                .modifiers = .{},
            } });
        }
    }

    fn put(w: *Window, text: []const u8) void {
        if (text.len > 0) w.emit(.{ .text = text });
    }
};

fn layerClass(_: Id, _: Sel) callconv(.c) Id {
    return classOf("CAMetalLayer");
}

fn yes(_: Id, _: Sel) callconv(.c) u8 {
    return 1;
}

fn nothing(_: Id, _: Sel) callconv(.c) Id {
    return null;
}

fn ignore(_: Id, _: Sel, _: Id) callconv(.c) void {}

fn layout(self: Id, _: Sel) callconv(.c) void {
    objc.sendSuper(void, self, "UIView", "layoutSubviews", .{});
    const w = owner(self) orelse return;
    w.emit(.{ .resize = w.readSize() });
}

fn refreshed(self: Id, _: Sel, link: Id) callconv(.c) void {
    const w = owner(self) orelse return send(void, link, "setPaused:", .{@as(u8, 1)});
    if (!w.ticking.load(.acquire)) return send(void, link, "setPaused:", .{@as(u8, 1)});
    w.cb_ns.store(loop.monotonicNs(), .release);
    w.cb_cpu.store(w.cpu.read(), .release);
    const begun = send(f64, link, "timestamp", .{});
    const slot_ns = (send(f64, link, "targetTimestamp", .{}) - begun) * std.time.ns_per_s;
    if (slot_ns >= std.time.ns_per_ms and slot_ns <= std.time.ns_per_s)
        w.period_ns.store(@intFromFloat(slot_ns), .release);
    const age: f64 = @max(w.shared.media_time() - begun, 0);
    w.vsync.store(loop.monotonicNs() -| @as(u64, @intFromFloat(age * std.time.ns_per_s)), .release);
    if (w.wake) |waker| waker.wake();
}

fn resumeLink(link: Id) void {
    const Resume = struct {
        fn run(held: ?*anyopaque) callconv(.c) void {
            send(void, held, "setPaused:", .{@as(u8, 0)});
            send(void, held, "release", .{});
        }
    };
    dispatch_async_f(&_dispatch_main_q, send(Id, link, "retain", .{}), Resume.run);
}

fn insetsChanged(self: Id, _: Sel) callconv(.c) void {
    objc.sendSuper(void, self, "UIView", "safeAreaInsetsDidChange", .{});
    const w = owner(self) orelse return;
    w.emit(.{ .insets = w.safeInsets() });
}

fn traitsChanged(self: Id, _: Sel, previous: Id) callconv(.c) void {
    objc.sendSuper(void, self, "UIView", "traitCollectionDidChange:", .{previous});
    const w = owner(self) orelse return;
    w.refreshAppearance();
}

fn touches(self: Id, set: Id, phase: api.TouchPhase) void {
    const w = owner(self) orelse return log.warn("touch dropped: the view has no window", .{});
    w.in_ns.store(loop.monotonicNs(), .release);
    const all = send(Id, set, "allObjects", .{});
    const count = send(usize, all, "count", .{});
    for (0..count) |index| {
        const touch = send(Id, all, "objectAtIndex:", .{index}) orelse continue;
        const key = @intFromPtr(touch);
        const found = switch (phase) {
            .down => w.contacts.begin(key),
            .move => w.contacts.find(key),
            .up, .cancel => w.contacts.end(key),
        };
        const id = found orelse {
            if (phase == .down) log.warn("touch dropped: no free contact slot", .{});
            continue;
        };
        const point = send(Point, touch, "locationInView:", .{self});
        w.emit(.{ .touch = .{
            .id = id,
            .phase = phase,
            .x = @floatCast(point.x),
            .y = @floatCast(point.y),
        } });
    }
}

fn sweep(w: *Window, now: Id) void {
    var live: [32]usize = @splat(0);
    for (live[0..@min(send(usize, now, "count", .{}), live.len)], 0..) |*key, index| {
        const touch = send(Id, now, "objectAtIndex:", .{index}) orelse continue;
        if (send(isize, touch, "phase", .{}) != began) key.* = @intFromPtr(touch);
    }
    while (w.contacts.sweep(&live)) |id| {
        log.warn("touch {d} ended without an end event", .{id});
        w.emit(.{ .touch = .{ .id = id, .phase = .cancel, .x = 0, .y = 0 } });
    }
}

fn touchesBegan(self: Id, _: Sel, set: Id, event: Id) callconv(.c) void {
    if (owner(self)) |w| sweep(w, send(Id, send(Id, event, "allTouches", .{}), "allObjects", .{}));
    touches(self, set, .down);
}

fn touchesMoved(self: Id, _: Sel, set: Id, _: Id) callconv(.c) void {
    touches(self, set, .move);
}

fn touchesEnded(self: Id, _: Sel, set: Id, _: Id) callconv(.c) void {
    touches(self, set, .up);
}

fn touchesCancelled(self: Id, _: Sel, set: Id, _: Id) callconv(.c) void {
    touches(self, set, .cancel);
}

fn presses(self: Id, set: Id, down: bool) bool {
    const w = owner(self) orelse return false;
    const all = send(Id, set, "allObjects", .{});
    const count = send(usize, all, "count", .{});
    var forward = false;
    for (0..count) |index| {
        const press = send(Id, all, "objectAtIndex:", .{index}) orelse continue;
        const key = send(Id, press, "key", .{}) orelse {
            forward = true;
            continue;
        };
        const usage: u32 = @intCast(send(isize, key, "keyCode", .{}) & 0xffff);
        const bare = utf8(send(Id, key, "charactersIgnoringModifiers", .{}));
        const mods = apple_text.modifiersOf(send(usize, key, "modifierFlags", .{}));
        w.emit(.{ .key = .{
            .sym = input.keySym(usage, bare),
            .code = usage,
            .text = "",
            .down = down,
            .repeated = false,
            .modifiers = mods,
        } });
        if (mods.ctrl or mods.super) continue;
        if (w.text_input != null) {
            forward = true;
            continue;
        }
        const text = utf8(send(Id, key, "characters", .{}));
        if (down and apple_text.printable(text)) w.emit(.{ .text = text });
    }
    return forward;
}

fn pressesBegan(self: Id, _: Sel, set: Id, event: Id) callconv(.c) void {
    if (!presses(self, set, true)) return;
    const w = owner(self) orelse return;
    w.pressing = true;
    defer w.pressing = false;
    objc.sendSuper(void, self, "UIView", "pressesBegan:withEvent:", .{ set, event });
}

fn pressesEnded(self: Id, _: Sel, set: Id, event: Id) callconv(.c) void {
    if (!presses(self, set, false)) return;
    objc.sendSuper(void, self, "UIView", "pressesEnded:withEvent:", .{ set, event });
}

fn hasText(self: Id, _: Sel) callconv(.c) u8 {
    const w = owner(self) orelse return 0;
    return @intFromBool(document(w).len > 0);
}

fn insertText(self: Id, _: Sel, text_obj: Id) callconv(.c) void {
    const w = owner(self) orelse return;
    w.discard();
    const text = utf8(text_obj);
    if (std.mem.eql(u8, text, "\n")) {
        if (!w.pressing) w.tap(return_usage);
        return;
    }
    if (!apple_text.printable(text)) return;
    w.emit(.{ .text = text });
}

fn deleteBackward(self: Id, _: Sel) callconv(.c) void {
    const w = owner(self) orelse return;
    if (!w.pressing) w.tap(backspace_usage);
}

fn keyboardType(self: Id, _: Sel) callconv(.c) isize {
    const w = owner(self) orelse return 0;
    const ti = w.text_input orelse return 0;
    return input.keyboardType(ti.kind);
}

fn returnKeyType(self: Id, _: Sel) callconv(.c) isize {
    const w = owner(self) orelse return 0;
    const ti = w.text_input orelse return 0;
    return input.returnKeyType(ti.kind);
}

fn textInRange(self: Id, _: Sel, value: Id) callconv(.c) Id {
    const w = owner(self) orelse return null;
    const text = document(w);
    const bounds = span(value);
    const low = apple_text.utf16ToUtf8(text, bounds[0]);
    const high = apple_text.utf16ToUtf8(text, bounds[1]);
    return autoreleased(text[low..@max(low, high)]);
}

fn replaceRange(self: Id, _: Sel, value: Id, text_obj: Id) callconv(.c) void {
    const w = owner(self) orelse return;
    const ti = w.text_input orelse return;
    const bounds = span(value);
    const from = apple_text.utf16ToUtf8(ti.text, bounds[0]);
    const to = apple_text.utf16ToUtf8(ti.text, bounds[1]);
    const plan = input.replacement(ti.cursor, from, to);
    const gap = string(ti.text[plan.gap[0]..plan.gap[1]]);
    defer send(void, gap, "release", .{});
    if (plan.delete[0] > 0 or plan.delete[1] > 0) w.emit(.{ .delete_text = plan.delete });
    if (plan.gap_first) w.put(utf8(gap));
    w.put(utf8(text_obj));
    if (!plan.gap_first) w.put(utf8(gap));
}

fn selectedTextRange(self: Id, _: Sel) callconv(.c) Id {
    const w = owner(self) orelse return null;
    const ti = w.text_input orelse return range(0, 0);
    const selected = apple_text.selection(ti);
    return range(selected.location, selected.location + selected.length);
}

fn markedTextRange(self: Id, _: Sel) callconv(.c) Id {
    const w = owner(self) orelse return null;
    if (w.marked == null) return null;
    return range(w.marked_loc, w.marked_loc + length(utf8(w.marked)));
}

fn setMarkedText(self: Id, _: Sel, text_obj: Id, selected: Range) callconv(.c) void {
    const w = owner(self) orelse return;
    const text = utf8(text_obj);
    if (text.len == 0) {
        w.discard();
        return;
    }
    if (w.marked != null) send(void, w.marked, "release", .{});
    w.marked = send(Id, text_obj, "copy", .{});
    w.marked_loc = if (w.text_input) |ti| apple_text.selection(ti).location else 0;
    w.emit(.{ .preedit = apple_text.preedit(utf8(w.marked), selected) });
}

fn unmarkText(self: Id, _: Sel) callconv(.c) void {
    const w = owner(self) orelse return;
    const marked = w.marked orelse return;
    w.marked = null;
    defer send(void, marked, "release", .{});
    w.emit(.{ .preedit = .{ .text = "", .cursor = 0, .anchor = 0 } });
    w.put(utf8(marked));
}

fn beginning(_: Id, _: Sel) callconv(.c) Id {
    return position(0);
}

fn ending(self: Id, _: Sel) callconv(.c) Id {
    const w = owner(self) orelse return position(0);
    return position(length(document(w)));
}

fn rangeBetween(_: Id, _: Sel, from: Id, to: Id) callconv(.c) Id {
    return range(at(from), at(to));
}

fn positionOffset(self: Id, _: Sel, pos: Id, offset: isize) callconv(.c) Id {
    return positionDirection(self, null, pos, 2, offset);
}

fn positionDirection(
    self: Id,
    _: Sel,
    pos: Id,
    direction: isize,
    offset: isize,
) callconv(.c) Id {
    const w = owner(self) orelse return null;
    const end = length(document(w));
    const next = input.step(at(pos), direction, offset, end) orelse return null;
    return position(next);
}

fn compare(_: Id, _: Sel, a: Id, b: Id) callconv(.c) isize {
    return switch (std.math.order(at(a), at(b))) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

fn distance(_: Id, _: Sel, from: Id, to: Id) callconv(.c) isize {
    return @as(isize, @intCast(at(to))) - @as(isize, @intCast(at(from)));
}

fn inputDelegate(self: Id, _: Sel) callconv(.c) Id {
    const w = owner(self) orelse return null;
    return w.input_delegate;
}

fn setInputDelegate(self: Id, _: Sel, delegate: Id) callconv(.c) void {
    const w = owner(self) orelse return;
    w.input_delegate = delegate;
}

fn tokenizer(self: Id, _: Sel) callconv(.c) Id {
    const w = owner(self) orelse return null;
    if (w.text_tokenizer == null) {
        const made = send(Id, classOf("UITextInputStringTokenizer"), "alloc", .{});
        w.text_tokenizer = send(Id, made, "initWithTextInput:", .{self});
    }
    return w.text_tokenizer;
}

fn farthest(_: Id, _: Sel, value: Id, direction: isize) callconv(.c) Id {
    const bounds = span(value);
    return position(if (direction == 3 or direction == 4) bounds[0] else bounds[1]);
}

fn extend(self: Id, _: Sel, pos: Id, direction: isize) callconv(.c) Id {
    const w = owner(self) orelse return null;
    const from = at(pos);
    const to = input.step(from, direction, 1, length(document(w))) orelse from;
    return range(from, to);
}

fn writingDirection(_: Id, _: Sel, _: Id, _: isize) callconv(.c) isize {
    return 0;
}

fn setWritingDirection(_: Id, _: Sel, _: isize, _: Id) callconv(.c) void {}

fn caretFor(self: Id, _: Sel, _: Id) callconv(.c) Rect {
    const w = owner(self) orelse return .{};
    const ti = w.text_input orelse return .{};
    return .{
        .origin = .{ .x = ti.caret.x, .y = ti.caret.y },
        .size = .{ .x = @max(ti.caret.w, 1), .y = @max(ti.caret.h, 16) },
    };
}

fn selectionRects(_: Id, _: Sel, _: Id) callconv(.c) Id {
    return send(Id, classOf("NSArray"), "array", .{});
}

fn closest(self: Id, _: Sel, _: Point) callconv(.c) Id {
    const w = owner(self) orelse return null;
    return position(cursorOf(w));
}

fn closestWithin(self: Id, _: Sel, _: Point, value: Id) callconv(.c) Id {
    const w = owner(self) orelse return null;
    const bounds = span(value);
    return position(std.math.clamp(cursorOf(w), bounds[0], bounds[1]));
}

fn rangeAtPoint(self: Id, _: Sel, _: Point) callconv(.c) Id {
    return selectedTextRange(self, null);
}

fn rangeStart(self: Id, _: Sel) callconv(.c) Id {
    return position(span(self)[0]);
}

fn rangeEnd(self: Id, _: Sel) callconv(.c) Id {
    return position(span(self)[1]);
}

fn rangeEmpty(self: Id, _: Sel) callconv(.c) u8 {
    const bounds = span(self);
    return @intFromBool(bounds[0] == bounds[1]);
}

fn launched(self: Id, _: Sel, _: Id, _: Id) callconv(.c) u8 {
    const rt = shared.?.rt;
    const center = send(Id, classOf("NSNotificationCenter"), "defaultCenter", .{});
    const name = string("UIKeyboardWillChangeFrameNotification");
    defer send(void, name, "release", .{});
    const observe = "addObserver:selector:name:object:";
    const changed = rt.sel_registerName("keyboardChanged:");
    send(void, center, observe, .{ self, changed, name, @as(Id, null) });
    @import("uikit_power.zig").watch(uikit);
    return 1;
}

fn configure(_: Id, _: Sel, _: Id, session: Id, _: Id) callconv(.c) Id {
    const role = send(Id, session, "role", .{});
    const kind = classOf("UISceneConfiguration");
    const made = send(Id, kind, "configurationWithName:sessionRole:", .{ @as(Id, null), role });
    send(void, made, "setDelegateClass:", .{classOf("ZuiSceneDelegate")});
    return made;
}

fn connected(self: Id, _: Sel, scene: Id, _: Id, _: Id) callconv(.c) void {
    const s = &shared.?;
    s.scene = scene;
    log.info("scene connected at {d} ns", .{loop.monotonicNs()});
    if (s.window) |w| {
        send(void, w.window, "setWindowScene:", .{scene});
        send(void, w.window, "makeKeyAndVisible", .{});
    }
    const later = "performSelector:withObject:afterDelay:";
    const begin = s.rt.sel_registerName("zuiStart");
    send(void, self, later, .{ begin, @as(Id, null), @as(f64, 0) });
}

fn disconnected(_: Id, _: Sel, _: Id) callconv(.c) void {
    shared.?.scene = null;
}

fn started(_: Id, _: Sel) callconv(.c) void {
    const given = start orelse return;
    start = null;
    files.restore();
    const thread = std.Thread.spawn(.{}, finish, .{given}) catch |err| {
        log.err("start thread failed: {s}", .{@errorName(err)});
        return finish(given);
    };
    thread.detach();
}

fn finish(given: Start) void {
    std.process.exit(given.run(given.context));
}

fn textOf(event: *api.Event) ?*[]const u8 {
    return switch (event.*) {
        .text, .paste, .picked => |*text| text,
        .preedit => |*edit| &edit.text,
        .key => |*key| &key.text,
        else => null,
    };
}

fn drop(note: Note) void {
    if (note.text != null) send(void, note.text, "release", .{});
}

fn failed(step: []const u8) error{Unavailable} {
    log.err("window open failed at {s}", .{step});
    return error.Unavailable;
}

pub fn onMain(
    comptime function: anytype,
    args: std.meta.ArgsTuple(@TypeOf(function)),
) @typeInfo(@TypeOf(function)).@"fn".return_type.? {
    const Call = struct {
        args: @TypeOf(args),
        result: @typeInfo(@TypeOf(function)).@"fn".return_type.? = undefined,

        fn run(raw: ?*anyopaque) void {
            const call: *@This() = @ptrCast(@alignCast(raw.?));
            call.result = @call(.auto, function, call.args);
        }
    };
    var call: Call = .{ .args = args };
    objc.onMain(&call, Call.run, true);
    return call.result;
}

fn backgrounded(_: Id, _: Sel, _: Id) callconv(.c) void {
    const w = current() orelse return;
    w.emit(.{ .lifecycle = .background });
}

fn foregrounded(_: Id, _: Sel, _: Id) callconv(.c) void {
    const w = current() orelse return;
    w.emit(.{ .lifecycle = .foreground });
}

fn activated(_: Id, _: Sel, _: Id) callconv(.c) void {
    api.power.move();
}

fn warned(_: Id, _: Sel, _: Id) callconv(.c) void {
    const w = current() orelse return;
    w.emit(.{ .lifecycle = .memory_warning });
}

fn keyboardChanged(_: Id, _: Sel, note: Id) callconv(.c) void {
    const w = current() orelse return;
    const info = send(Id, note, "userInfo", .{});
    const key = string("UIKeyboardFrameEndUserInfoKey");
    defer send(void, key, "release", .{});
    const value = send(Id, info, "objectForKey:", .{key}) orelse return;
    const frame = send(Rect, value, "CGRectValue", .{});
    const local = send(Rect, w.view, "convertRect:fromView:", .{ frame, @as(Id, null) });
    const bounds = objc.rect(w.view, "bounds");
    w.emit(.{ .keyboard = input.keyboardArea(rectOf(local), rectOf(bounds)) });
}
