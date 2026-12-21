//! Asynchronous Zalo backend engine running on GZig's `TaskPool` + `UiQueue`.
//! Real HTTPS flows:
//! 1. `QrRequestJob` -> `QrScanPollJob` -> `QrConfirmPollJob`
//! 2. `BootstrapSessionJob` -> `getLoginInfo` + `saveSession` + `getfriends`
//! 3. `RealSendJob` -> `POST /api/message/sms` (real encrypted Zalo message delivery!)

const std = @import("std");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");
const zalo_qr = @import("zalo_qr.zig");
const zalo_api = @import("zalo_api.zig");

pub const BootstrapResult = struct {
    session: ?zalo_api.ZaloSession = null,
    friends: std.ArrayList(zalo_api.FriendEntry) = .empty,
    err_msg: ?[]u8 = null,

    pub fn deinit(self: *BootstrapResult, alloc: std.mem.Allocator) void {
        if (self.session) |*s| s.deinit(alloc);
        for (self.friends.items) |*f| f.deinit(alloc);
        self.friends.deinit(alloc);
        if (self.err_msg) |e| alloc.free(e);
    }
};

pub const SendResult = struct {
    conv_idx: usize,
    msg_idx: usize,
    ok: bool,
    err_msg: ?[]u8 = null,
    frame_len: usize = 0,
    frame_hex: []u8 = &.{},
    latency_us: u64 = 0,

    pub fn deinit(self: *SendResult, alloc: std.mem.Allocator) void {
        if (self.err_msg) |e| alloc.free(e);
        if (self.frame_hex.len > 0) alloc.free(self.frame_hex);
    }
};

/// Background job: fetch a real Zalo QR ticket + 512x512 PNG from `wpa.zaloapp.com`.
pub const QrRequestJob = struct {
    gpa: std.mem.Allocator,
    user_ctx: ?*anyopaque,
    generation: u64,
    imei: []u8,
    computer_name: []const u8,
    on_complete: *const fn (
        user_ctx: ?*anyopaque,
        generation: u64,
        ticket: ?zalo_qr.QrTicket,
        err_msg: ?[]const u8,
        wc: *gzig.WindowContext,
    ) void,
    ticket: ?zalo_qr.QrTicket = null,
    err_msg: ?[]u8 = null,

    pub fn work(raw: ?*anyopaque) void {
        const self: *QrRequestJob = @ptrCast(@alignCast(raw.?));
        const io = std.Io.Threaded.global_single_threaded.io();
        if (zalo_qr.requestQr(self.gpa, io, self.imei, self.computer_name)) |t| {
            self.ticket = t;
        } else |err| {
            self.err_msg = switch (err) {
                error.QrRateLimited => self.gpa.dupe(u8, "Quá nhiều yêu cầu tạo mã QR (18012). Vui lòng đợi vài chục giây rồi thử lại.") catch null,
                else => std.fmt.allocPrint(self.gpa, "Không thể lấy mã QR ({s}). Kiểm tra kết nối mạng rồi thử lại.", .{@errorName(err)}) catch null,
            };
        }
    }

    pub fn onUiDone(raw: ?*anyopaque, wc: *gzig.WindowContext) void {
        const self: *QrRequestJob = @ptrCast(@alignCast(raw.?));
        const gpa = self.gpa;
        const taken = self.ticket;
        self.ticket = null;
        self.on_complete(self.user_ctx, self.generation, taken, self.err_msg, wc);
        if (self.err_msg) |e| gpa.free(e);
        gpa.free(self.imei);
        gpa.destroy(self);
    }
};

/// Background job: long-poll `chk_wait_scan`.
pub const QrScanPollJob = struct {
    gpa: std.mem.Allocator,
    user_ctx: ?*anyopaque,
    generation: u64,
    url: []u8,
    on_complete: *const fn (?*anyopaque, u64, *zalo_qr.ScanPollResult, *gzig.WindowContext) void,
    result: zalo_qr.ScanPollResult = .waiting,

    pub fn work(raw: ?*anyopaque) void {
        const self: *QrScanPollJob = @ptrCast(@alignCast(raw.?));
        const io = std.Io.Threaded.global_single_threaded.io();
        self.result = zalo_qr.pollScanOnce(self.gpa, io, self.url) catch |err| .{
            .failed = std.fmt.allocPrint(self.gpa, "Lỗi poll QR: {s}", .{@errorName(err)}) catch &.{},
        };
    }

    pub fn onUiDone(raw: ?*anyopaque, wc: *gzig.WindowContext) void {
        const self: *QrScanPollJob = @ptrCast(@alignCast(raw.?));
        const gpa = self.gpa;
        self.on_complete(self.user_ctx, self.generation, &self.result, wc);
        self.result.deinit(gpa);
        gpa.free(self.url);
        gpa.destroy(self);
    }
};

/// Background job: long-poll `chk_wait_cfirm` (`pc-status`).
pub const QrConfirmPollJob = struct {
    gpa: std.mem.Allocator,
    user_ctx: ?*anyopaque,
    generation: u64,
    url: []u8,
    on_complete: *const fn (?*anyopaque, u64, *zalo_qr.ConfirmPollResult, *gzig.WindowContext) void,
    result: zalo_qr.ConfirmPollResult = .waiting,

    pub fn work(raw: ?*anyopaque) void {
        const self: *QrConfirmPollJob = @ptrCast(@alignCast(raw.?));
        const io = std.Io.Threaded.global_single_threaded.io();
        self.result = zalo_qr.pollConfirmOnce(self.gpa, io, self.url) catch |err| .{
            .failed = std.fmt.allocPrint(self.gpa, "Lỗi xác nhận QR: {s}", .{@errorName(err)}) catch &.{},
        };
    }

    pub fn onUiDone(raw: ?*anyopaque, wc: *gzig.WindowContext) void {
        const self: *QrConfirmPollJob = @ptrCast(@alignCast(raw.?));
        const gpa = self.gpa;
        self.on_complete(self.user_ctx, self.generation, &self.result, wc);
        self.result.deinit(gpa);
        gpa.free(self.url);
        gpa.destroy(self);
    }
};

/// Background job: calls `getLoginInfo` (if needed), persists `gzig_session.json`,
/// and fetches the user's REAL Zalo friends list (`getfriends`)!
pub const BootstrapSessionJob = struct {
    gpa: std.mem.Allocator,
    user_ctx: ?*anyopaque,
    imei: []u8,
    computer_name: []const u8,
    zpw_sek: []u8,
    fallback_name: []u8,
    existing_session: ?zalo_api.ZaloSession = null,
    on_complete: *const fn (?*anyopaque, *BootstrapResult, *gzig.WindowContext) void,
    res: BootstrapResult = .{},

    pub fn work(raw: ?*anyopaque) void {
        const self: *BootstrapSessionJob = @ptrCast(@alignCast(raw.?));
        const io = std.Io.Threaded.global_single_threaded.io();

        var sess = if (self.existing_session) |ex| blk: {
            self.existing_session = null;
            break :blk ex;
        } else zalo_api.fetchLoginInfo(
            self.gpa,
            io,
            self.imei,
            self.computer_name,
            self.zpw_sek,
            self.fallback_name,
        ) catch |err| {
            self.res.err_msg = std.fmt.allocPrint(
                self.gpa,
                "Lỗi getLoginInfo ({s}). Hãy thử đăng nhập QR lại.",
                .{@errorName(err)},
            ) catch null;
            return;
        };

        // Save session for instant restore next launch
        zalo_api.saveSession(self.gpa, io, &sess) catch {};

        // Fetch real Zalo friends list
        if (zalo_api.fetchFriends(self.gpa, io, &sess)) |friends| {
            self.res.friends = friends;
        } else |err| {
            self.res.err_msg = std.fmt.allocPrint(
                self.gpa,
                "Đã đăng nhập nhưng lỗi tải danh bạ ({s})",
                .{@errorName(err)},
            ) catch null;
        }
        self.res.session = sess;
    }

    pub fn onUiDone(raw: ?*anyopaque, wc: *gzig.WindowContext) void {
        const self: *BootstrapSessionJob = @ptrCast(@alignCast(raw.?));
        const gpa = self.gpa;
        self.on_complete(self.user_ctx, &self.res, wc);
        self.res.deinit(gpa);
        if (self.existing_session) |*ex| ex.deinit(gpa);
        gpa.free(self.imei);
        gpa.free(self.zpw_sek);
        gpa.free(self.fallback_name);
        gpa.destroy(self);
    }
};

/// Background job: ACTUALLY SENDS a real encrypted Zalo message (`POST /api/message/sms`)!
pub const RealSendJob = struct {
    gpa: std.mem.Allocator,
    user_ctx: ?*anyopaque,
    session: zalo_api.ZaloSession,
    conv_idx: usize,
    msg_idx: usize,
    to_id: []u8,
    text: []u8,
    on_complete: *const fn (?*anyopaque, *SendResult, *gzig.WindowContext) void,
    res: SendResult = .{ .conv_idx = 0, .msg_idx = 0, .ok = false },

    pub fn work(raw: ?*anyopaque) void {
        const self: *RealSendJob = @ptrCast(@alignCast(raw.?));
        const io = std.Io.Threaded.global_single_threaded.io();
        var timer = gzig.compat.MonotonicTimer.init(io);

        self.res.conv_idx = self.conv_idx;
        self.res.msg_idx = self.msg_idx;

        if (protocol.encodeFrame(self.gpa, 501, 1, 1, self.text)) |wire| {
            defer self.gpa.free(wire);
            self.res.frame_len = wire.len;
            self.res.frame_hex = protocol.formatHexPreview(self.gpa, wire, 18) catch &.{};
        } else |_| {}

        if (zalo_api.sendTextMessage(self.gpa, io, &self.session, self.to_id, self.text)) |_| {
            self.res.ok = true;
        } else |err| {
            self.res.ok = false;
            self.res.err_msg = std.fmt.allocPrint(self.gpa, "Gửi thất bại ({s})", .{@errorName(err)}) catch null;
        }
        self.res.latency_us = @intCast(@max(@as(i128, 1), @divTrunc(timer.lapNs(), 1000)));
    }

    pub fn onUiDone(raw: ?*anyopaque, wc: *gzig.WindowContext) void {
        const self: *RealSendJob = @ptrCast(@alignCast(raw.?));
        const gpa = self.gpa;
        self.on_complete(self.user_ctx, &self.res, wc);
        self.res.deinit(gpa);
        self.session.deinit(gpa);
        gpa.free(self.to_id);
        gpa.free(self.text);
        gpa.destroy(self);
    }
};
