//! ctdozlite-gzig — Real Native Zalo PC Client powered by GZig (Zig 0.16.0, zero external deps).

const std = @import("std");
const builtin = @import("builtin");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");
const zalo_qr = @import("zalo_qr.zig");
const zalo_api = @import("zalo_api.zig");
const icons_mod = @import("icons.zig");
const win_chrome = @import("win_chrome.zig");
const backend = @import("backend.zig");
const model_mod = @import("model.zig");
const ui = @import("ui.zig");

const ZaloModel = model_mod.ZaloModel;
const WindowContext = gzig.WindowContext;
const AnyElement = gzig.AnyElement;

fn renderAppErased(raw: ?*anyopaque, wc: *WindowContext) anyerror!AnyElement {
    const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
    return ui.renderApp(m, wc);
}

pub fn main(init: std.process.Init) !void {
    // Use DebugAllocator in Debug for leak checking; use lean c_allocator in Release builds.
    var dbg: std.heap.DebugAllocator(.{}) = .init;
    defer if (builtin.mode == .Debug) std.debug.assert(dbg.deinit() == .ok);
    const gpa = if (builtin.mode == .Debug) dbg.allocator() else std.heap.c_allocator;

    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var smoke_test = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--smoke-test")) smoke_test = true;
    }

    var nat = try gzig.NativeBackend.init(gpa, .{
        .title = "ctdozlite · GZig",
        .width = 1140,
        .height = 740,
    });
    defer nat.deinit();

    var app = try gzig.App.init(gpa, nat.window, nat.renderer, nat.text_system);
    defer app.deinit();

    const model = try ZaloModel.init(gpa, &app.wc);
    defer model.deinit();
    model.chrome = win_chrome.WindowChrome.init(nat.window.nativeHandle());
    model.chrome.enableFrameless();

    if (smoke_test) {
        model.auto_poll_scan = false;
        try model.startQrLogin();
        model.pool.waitAll();
        _ = app.wc.drainUiTasks();
        model.qr_generation +%= 1;

        for (0..3) |_| {
            _ = try app.stepOnce(model, renderAppErased, model.clearColor(), .vsync);
            app.wc.invalidate();
        }
        const qr_w: u32 = if (model.qr_ticket) |t| t.qr_image.width else 0;
        const qr_h: u32 = if (model.qr_ticket) |t| t.qr_image.height else 0;
        std.debug.print(
            "CTDOZLITE_GZIG_QR_SMOKE: phase={s} qr={}x{} draw_calls={} prims={}\n",
            .{
                @tagName(model.qr_phase),
                qr_w,
                qr_h,
                app.wc.last_stats.draw_calls,
                app.wc.last_stats.total_primitives,
            },
        );
        std.debug.assert(app.wc.last_stats.draw_calls <= 8);
        return;
    }

    // Live startup: restore saved `gzig_session.json` or start real Zalo QR login
    // (gzig.App.run automatically trims startup working-set pages after frame 2)
    try model.startOrRestore();
    try app.run(model, renderAppErased, model.clearColor(), .vsync);
}

// =============================================================================
// OFFLINE UNIT & HEADLESS BENCHMARK TESTS
// =============================================================================

test {
    _ = protocol;
    _ = zalo_qr;
    _ = zalo_api;
    _ = icons_mod;
    _ = backend;
}

const CountingAllocator = struct {
    backing: std.mem.Allocator,
    counting: bool = false,
    alloc_count: usize = 0,

    fn allocator(self: *CountingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: std.mem.Allocator.VTable = .{
        .alloc = allocImpl,
        .resize = resizeImpl,
        .remap = remapImpl,
        .free = freeImpl,
    };

    fn allocImpl(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (self.counting) self.alloc_count += 1;
        return self.backing.rawAlloc(len, alignment, ret_addr);
    }

    fn resizeImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (self.counting and new_len > memory.len) self.alloc_count += 1;
        return self.backing.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remapImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        if (self.counting and new_len > memory.len) self.alloc_count += 1;
        return self.backing.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn freeImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret_addr);
    }
};

test "QR Login screen with vector icons runs 50 steady-state frames with 0 allocs and <= 8 draw calls" {
    var counter: CountingAllocator = .{ .backing = std.testing.allocator };
    const gpa = counter.allocator();

    var mw = gzig.window.MockWindow.init(gpa, .{ .width = 1140, .height = 740 });
    defer mw.deinitState();
    var mock_ts = gzig.text_system.MockTextSystem.init(8.0);
    var nr: gzig.renderer.NullGpuRenderer = .{};

    var app = try gzig.App.init(gpa, mw.window(), nr.renderer(), mock_ts.textSystem());
    defer app.deinit();

    const model = try ZaloModel.init(gpa, &app.wc);
    defer model.deinit();

    try std.testing.expectEqual(model_mod.AppScreen.qr_login, model.screen);
    try std.testing.expectEqual(@as(usize, 0), model.conversations.items.len);

    for (0..5) |_| {
        app.wc.invalidate();
        _ = try app.stepOnce(model, renderAppErased, model.clearColor(), .vsync);
    }

    counter.counting = true;
    for (0..50) |_| {
        app.wc.invalidate();
        _ = try app.stepOnce(model, renderAppErased, model.clearColor(), .vsync);
    }
    counter.counting = false;

    try std.testing.expectEqual(@as(usize, 0), counter.alloc_count);
    try std.testing.expect(nr.stats.draw_calls <= 8);
}
