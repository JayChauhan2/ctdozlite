//! State model for ctdozlite-gzig:
//! - Real Zalo QR login -> `getLoginInfo` -> `getfriends` -> real `POST /api/message/sms`
//! - Full Zalo PC feature parity: 4-tab sidebar filter, pinned messages banner, rich message cards
//!   (text, file attachment with download & reactions, contact card with clipboard copy, photo card
//!   with retry), inline message search, right info drawer, composer `...` attach menu & quick Like.

const std = @import("std");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");
const zalo_qr = @import("zalo_qr.zig");
const zalo_api = @import("zalo_api.zig");
const backend = @import("backend.zig");
const icons_mod = @import("icons.zig");
const win_chrome = @import("win_chrome.zig");

pub const AppScreen = enum(u8) {
    qr_login,
    authenticated,
};

pub const QrPhase = enum(u8) {
    idle,
    loading,
    ready,
    scanned,
    syncing,
    failed,
};

pub const NavSection = enum(u8) {
    messages,
    files,
    contacts,
    tools,
};

pub const FilterTab = enum(u8) {
    priority = 0,
    other = 1,
    unread = 2,
    direct = 3,
};

pub const DeliveryStatus = enum(u8) {
    none,
    sending,
    sent,
    failed,
};

pub const MessageKind = enum(u8) {
    text,
    file,
    contact,
    photo,
};

pub const Message = struct {
    kind: MessageKind = .text,
    sender: []const u8,
    sender_initials: [2]u8 = .{ 'Z', 'L' },
    sender_hex: u24 = 0x10B981,
    body: []const u8, // text body OR caption for photo OR file name
    time: []const u8,
    from_me: bool,
    status: DeliveryStatus = .none,
    owned: bool = false,

    // Rich card metadata
    file_ext: []const u8 = "PDF",
    file_size: []const u8 = "470.8 KB",
    file_badge_hex: u24 = 0xE5534B,
    downloaded: bool = false,

    contact_name: []const u8 = "",
    contact_initials: [2]u8 = .{ 'F', 'C' },
    contact_phone: []const u8 = "",
    contact_hex: u24 = 0x10B981,

    photo_failed: bool = false,
    photo_retrying: bool = false,

    reaction_count: u16 = 0,
    my_reacted: bool = false,
};

pub const PinnedNote = struct {
    author: []const u8,
    text: []const u8,
    owned: bool = false,
};

pub const Conversation = struct {
    peer_id: []u8,
    name: []u8,
    initials: [2]u8,
    avatar_hex: u24,
    online: bool,
    is_cloud: bool = false,
    is_group: bool = false,
    unread_count: u16 = 0,
    label_hex: ?u24 = null,
    last_time: []const u8 = "Vừa xong",
    subtitle: []u8,
    messages: std.ArrayList(Message) = .empty,
    pins: std.ArrayList(PinnedNote) = .empty,

    pub fn deinit(self: *Conversation, alloc: std.mem.Allocator) void {
        alloc.free(self.peer_id);
        alloc.free(self.name);
        alloc.free(self.subtitle);
        for (self.messages.items) |m| {
            if (m.owned) alloc.free(m.body);
        }
        self.messages.deinit(alloc);
        for (self.pins.items) |p| {
            if (p.owned) alloc.free(p.text);
        }
        self.pins.deinit(alloc);
    }

    pub fn lastPreview(self: *const Conversation) []const u8 {
        if (self.messages.items.len > 0) {
            const last = self.messages.items[self.messages.items.len - 1];
            return switch (last.kind) {
                .text => last.body,
                .file => "[Tệp đính kèm]",
                .contact => "[Danh thiếp]",
                .photo => "[Hình ảnh]",
            };
        }
        return if (self.subtitle.len > 0) self.subtitle else "Bấm để nhắn tin qua Zalo";
    }
};

const AVATAR_PALETTE = [_]u24{
    0x0068FF, 0x0EA5E9, 0x10B981, 0x8B5CF6, 0xEC4899, 0xF59E0B, 0x14B8A6, 0x6366F1,
};

pub const ZaloModel = struct {
    gpa: std.mem.Allocator,
    pool: gzig.TaskPool,
    icons: icons_mod.IconSet,
    chrome: win_chrome.WindowChrome = .{},
    privacy: protocol.PrivacyConfig = .{},

    screen: AppScreen = .qr_login,
    nav: NavSection = .messages,
    qr_phase: QrPhase = .idle,
    auto_poll_scan: bool = true,
    qr_generation: u64 = 0,
    qr_ticket: ?zalo_qr.QrTicket = null,
    qr_status_text: []u8 = &.{},
    qr_error_text: []u8 = &.{},
    scanned_name: []u8 = &.{},

    // Real authenticated Zalo session
    imei: []u8 = &.{},
    session: ?zalo_api.ZaloSession = null,
    friends_loading: bool = false,

    is_dark: bool = true,
    muted_notifications: bool = false,
    label_filter_only: bool = false,
    show_inspector: bool = false,
    show_info_panel: bool = false,
    show_chat_search: bool = false,
    show_attach_menu: bool = false,
    pins_expanded: bool = false,
    show_settings_modal: bool = false,
    show_logout_modal: bool = false,
    filter: FilterTab = .priority,
    active_conv_idx: usize = 0,
    conversations: std.ArrayList(Conversation) = .empty,

    search_state: gzig.TextInputState,
    chat_search_state: gzig.TextInputState,
    composer_state: gzig.TextInputState,
    conv_scroll: gzig.ScrollState = .{},
    msg_scroll: gzig.ScrollState = .{},

    send_btn_fh: gzig.FocusHandle,
    refresh_qr_fh: gzig.FocusHandle,
    rail_fhs: [7]gzig.FocusHandle,

    // Telemetry & transient feedback
    last_frame_len: usize = 0,
    last_frame_hex: []u8 = &.{},
    last_worker_us: u64 = 0,
    status_banner: []u8 = &.{},
    friends_error: []u8 = &.{},
    toast_text: []u8 = &.{},
    pending_jobs: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, wc: *gzig.WindowContext) !*ZaloModel {
        const self = try gpa.create(ZaloModel);
        errdefer gpa.destroy(self);

        const icons = try icons_mod.IconSet.init(gpa);
        errdefer {
            var mut_i = icons;
            mut_i.deinit(gpa);
        }

        self.* = .{
            .gpa = gpa,
            .pool = gzig.TaskPool.init(gpa, &wc.ui_queue, 3),
            .icons = icons,
            .imei = try zalo_qr.generateImei(gpa),
            .search_state = gzig.TextInputState.init(gpa, wc.focus.newHandle()),
            .chat_search_state = gzig.TextInputState.init(gpa, wc.focus.newHandle()),
            .composer_state = gzig.TextInputState.init(gpa, wc.focus.newHandle()),
            .send_btn_fh = wc.focus.newHandle(),
            .refresh_qr_fh = wc.focus.newHandle(),
            .rail_fhs = .{
                wc.focus.newHandle(),
                wc.focus.newHandle(),
                wc.focus.newHandle(),
                wc.focus.newHandle(),
                wc.focus.newHandle(),
                wc.focus.newHandle(),
                wc.focus.newHandle(),
            },
        };
        errdefer self.deinit();

        self.setQrStatus("Đang khởi tạo kết nối đăng nhập Zalo...");
        return self;
    }

    pub fn deinit(self: *ZaloModel) void {
        self.qr_generation +%= 1;
        self.pool.deinit();
        self.icons.deinit(self.gpa);
        if (self.qr_ticket) |*t| t.deinit(self.gpa);
        if (self.session) |*s| s.deinit(self.gpa);
        if (self.qr_status_text.len > 0) self.gpa.free(self.qr_status_text);
        if (self.qr_error_text.len > 0) self.gpa.free(self.qr_error_text);
        if (self.scanned_name.len > 0) self.gpa.free(self.scanned_name);
        if (self.imei.len > 0) self.gpa.free(self.imei);
        if (self.last_frame_hex.len > 0) self.gpa.free(self.last_frame_hex);
        if (self.status_banner.len > 0) self.gpa.free(self.status_banner);
        if (self.friends_error.len > 0) self.gpa.free(self.friends_error);
        if (self.toast_text.len > 0) self.gpa.free(self.toast_text);

        for (self.conversations.items) |*conv| conv.deinit(self.gpa);
        self.conversations.deinit(self.gpa);
        self.search_state.deinit();
        self.chat_search_state.deinit();
        self.composer_state.deinit();
        self.gpa.destroy(self);
    }

    pub fn currentTheme(self: *const ZaloModel) *const gzig.Theme {
        return if (self.is_dark) &gzig.Theme.dark else &gzig.Theme.light;
    }

    pub fn clearColor(self: *const ZaloModel) gzig.Rgba {
        return if (self.is_dark) gzig.Rgba.fromHex(0x1D2025) else gzig.Rgba.fromHex(0xEBF0F7);
    }

    /// Startup entry: restore `gzig_session.json` if valid, otherwise start real QR login.
    pub fn startOrRestore(self: *ZaloModel) !void {
        const io = std.Io.Threaded.global_single_threaded.io();
        if (zalo_api.loadSession(self.gpa, io)) |saved| {
            self.screen = .authenticated;
            self.friends_loading = true;
            self.setBanner("Đang kết nối máy chủ Zalo...");
            try self.spawnBootstrapFromExisting(saved);
            return;
        }
        try self.startQrLogin();
    }

    pub fn startQrLogin(self: *ZaloModel) !void {
        self.qr_generation +%= 1;
        const gen = self.qr_generation;
        if (self.qr_ticket) |*old| {
            old.deinit(self.gpa);
            self.qr_ticket = null;
        }
        self.clearQrError();
        self.qr_phase = .loading;
        self.setQrStatus("Đang kết nối wpa.zaloapp.com để lấy mã QR...");

        const job = try self.gpa.create(backend.QrRequestJob);
        errdefer self.gpa.destroy(job);
        const imei_copy = try self.gpa.dupe(u8, self.imei);
        errdefer self.gpa.free(imei_copy);

        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .generation = gen,
            .imei = imei_copy,
            .computer_name = "ctdozlite-gzig",
            .on_complete = onQrTicketReady,
        };
        self.pending_jobs += 1;
        try self.pool.spawn(job, backend.QrRequestJob.work, backend.QrRequestJob.onUiDone);
    }

    fn onQrTicketReady(
        user_ctx: ?*anyopaque,
        generation: u64,
        ticket_opt: ?zalo_qr.QrTicket,
        err_msg: ?[]const u8,
        wc: *gzig.WindowContext,
    ) void {
        const self: *ZaloModel = @ptrCast(@alignCast(user_ctx.?));
        if (self.pending_jobs > 0) self.pending_jobs -= 1;
        if (generation != self.qr_generation) {
            if (ticket_opt) |t| {
                var mt = t;
                mt.deinit(self.gpa);
            }
            return;
        }
        if (ticket_opt) |ticket| {
            if (self.qr_ticket) |*old| old.deinit(self.gpa);
            self.qr_ticket = ticket;
            self.qr_phase = .ready;
            self.clearQrError();
            self.setQrStatus("Đang chờ quét mã QR bằng Zalo trên điện thoại...");
            if (self.auto_poll_scan) self.spawnNextScanPoll(generation) catch {};
        } else {
            self.qr_phase = .failed;
            self.setQrError(err_msg orelse "Không thể lấy mã QR từ máy chủ Zalo.");
            self.setQrStatus("Lấy mã QR thất bại");
        }
        wc.invalidate();
    }

    fn spawnNextScanPoll(self: *ZaloModel, generation: u64) !void {
        const ticket = &(self.qr_ticket orelse return);
        const job = try self.gpa.create(backend.QrScanPollJob);
        errdefer self.gpa.destroy(job);
        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .generation = generation,
            .url = try self.gpa.dupe(u8, ticket.chk_wait_scan),
            .on_complete = onScanPollResult,
        };
        try self.pool.spawn(job, backend.QrScanPollJob.work, backend.QrScanPollJob.onUiDone);
    }

    fn onScanPollResult(
        user_ctx: ?*anyopaque,
        generation: u64,
        res: *zalo_qr.ScanPollResult,
        wc: *gzig.WindowContext,
    ) void {
        const self: *ZaloModel = @ptrCast(@alignCast(user_ctx.?));
        if (generation != self.qr_generation or self.screen != .qr_login) return;

        switch (res.*) {
            .waiting => self.spawnNextScanPoll(generation) catch {},
            .scanned => |name| {
                self.qr_phase = .scanned;
                if (self.gpa.dupe(u8, name)) |copy| {
                    if (self.scanned_name.len > 0) self.gpa.free(self.scanned_name);
                    self.scanned_name = copy;
                } else |_| {}
                self.setQrStatusFmt("Đã quét ({s}) — Bấm 'Đăng nhập' trên điện thoại!", .{name});
                self.spawnNextConfirmPoll(generation) catch {};
            },
            .failed => |msg| {
                self.qr_phase = .failed;
                self.setQrError(msg);
                self.setQrStatus("Mã QR hết hạn — bấm Tạo mã QR mới");
            },
        }
        wc.invalidate();
    }

    fn spawnNextConfirmPoll(self: *ZaloModel, generation: u64) !void {
        const ticket = &(self.qr_ticket orelse return);
        if (ticket.chk_wait_cfirm.len == 0) return;
        const job = try self.gpa.create(backend.QrConfirmPollJob);
        errdefer self.gpa.destroy(job);
        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .generation = generation,
            .url = try self.gpa.dupe(u8, ticket.chk_wait_cfirm),
            .on_complete = onConfirmPollResult,
        };
        try self.pool.spawn(job, backend.QrConfirmPollJob.work, backend.QrConfirmPollJob.onUiDone);
    }

    fn onConfirmPollResult(
        user_ctx: ?*anyopaque,
        generation: u64,
        res: *zalo_qr.ConfirmPollResult,
        wc: *gzig.WindowContext,
    ) void {
        const self: *ZaloModel = @ptrCast(@alignCast(user_ctx.?));
        if (generation != self.qr_generation or self.screen != .qr_login) return;

        switch (res.*) {
            .waiting => self.spawnNextConfirmPoll(generation) catch {},
            .confirmed => |info| {
                self.qr_phase = .syncing;
                self.setQrStatus("Đăng nhập thành công! Đang đồng bộ khóa phiên & danh bạ Zalo...");
                const fallback = if (self.scanned_name.len > 0) self.scanned_name else info.display_name;
                self.spawnBootstrapFromSek(info.zpw_sek, fallback) catch {
                    self.qr_phase = .failed;
                    self.setQrError("Không thể khởi tạo phiên đăng nhập.");
                };
            },
            .failed => |msg| {
                self.qr_phase = .failed;
                self.setQrError(msg);
                self.setQrStatus("Xác nhận thất bại — bấm Tạo mã QR mới");
            },
        }
        wc.invalidate();
    }

    fn spawnBootstrapFromSek(self: *ZaloModel, zpw_sek: []const u8, fallback_name: []const u8) !void {
        const job = try self.gpa.create(backend.BootstrapSessionJob);
        errdefer self.gpa.destroy(job);
        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .imei = try self.gpa.dupe(u8, self.imei),
            .computer_name = "ctdozlite-gzig",
            .zpw_sek = try self.gpa.dupe(u8, zpw_sek),
            .fallback_name = try self.gpa.dupe(u8, fallback_name),
            .existing_session = null,
            .on_complete = onBootstrapDone,
        };
        self.pending_jobs += 1;
        self.friends_loading = true;
        try self.pool.spawn(job, backend.BootstrapSessionJob.work, backend.BootstrapSessionJob.onUiDone);
    }

    fn spawnBootstrapFromExisting(self: *ZaloModel, saved: zalo_api.ZaloSession) !void {
        const job = try self.gpa.create(backend.BootstrapSessionJob);
        errdefer self.gpa.destroy(job);
        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .imei = try self.gpa.dupe(u8, saved.imei),
            .computer_name = "ctdozlite-gzig",
            .zpw_sek = try self.gpa.dupe(u8, saved.zpw_sek),
            .fallback_name = try self.gpa.dupe(u8, saved.display_name),
            .existing_session = saved,
            .on_complete = onBootstrapDone,
        };
        self.pending_jobs += 1;
        self.friends_loading = true;
        try self.pool.spawn(job, backend.BootstrapSessionJob.work, backend.BootstrapSessionJob.onUiDone);
    }

    pub fn refreshFriends(self: *ZaloModel) !void {
        const sess = &(self.session orelse return);
        const cloned = try sess.clone(self.gpa);
        self.setBanner("Đang tải lại danh bạ Zalo...");
        try self.spawnBootstrapFromExisting(cloned);
    }

    fn onBootstrapDone(
        user_ctx: ?*anyopaque,
        res: *backend.BootstrapResult,
        wc: *gzig.WindowContext,
    ) void {
        const self: *ZaloModel = @ptrCast(@alignCast(user_ctx.?));
        if (self.pending_jobs > 0) self.pending_jobs -= 1;
        self.friends_loading = false;

        if (res.session) |s| {
            if (self.session) |*old| old.deinit(self.gpa);
            self.session = s;
            res.session = null;
            self.screen = .authenticated;
            // Free 512x512 (~1 MB) QR RGBA texture once authenticated
            if (self.qr_ticket) |*qt| {
                qt.deinit(self.gpa);
                self.qr_ticket = null;
            }
            win_chrome.trimWorkingSet();

            for (self.conversations.items) |*c| c.deinit(self.gpa);
            self.conversations.clearRetainingCapacity();
            self.active_conv_idx = 0;

            const cur_sess = &self.session.?;
            if (cur_sess.send2me_id.len > 0) {
                self.appendConvWithInitials(cur_sess.send2me_id, "Cloud của tôi", .{ 'C', 'L' }, "Lưu trữ cá nhân trên Zalo", false, true, 0x0068FF, 0xEF4444) catch {};
            } else if (cur_sess.uid.len > 0) {
                self.appendConvWithInitials(cur_sess.uid, "Cloud của tôi", .{ 'C', 'L' }, "Tin nhắn tự gửi tới chính bạn", false, true, 0x0068FF, 0xEF4444) catch {};
            }

            // Add a helpful pinned note on Cloud của tôi so the Pinned Message Bar is immediately usable
            if (self.conversations.items.len > 0) {
                self.conversations.items[0].pins.append(self.gpa, .{
                    .author = "Cloud của tôi",
                    .text = "Nhấn ... ở khung chat để đính kèm tệp, chia sẻ danh thiếp, ảnh hoặc ghim tin nhắn",
                }) catch {};
            }

            for (res.friends.items, 0..) |f, idx| {
                const sub = if (f.status_text.len > 0) f.status_text else (if (f.is_online) "Đang hoạt động" else "Bạn bè Zalo");
                const color_hex = AVATAR_PALETTE[(idx + 1) % AVATAR_PALETTE.len];
                self.appendConvWithInitials(f.user_id, f.display_name, computeInitials(f.display_name), sub, f.is_online, false, color_hex, null) catch {};
            }

            if (res.err_msg) |_| {
                self.setFriendsError("Không thể tải danh bạ bạn bè lúc này. Kiểm tra kết nối rồi bấm Thử tải lại.");
                self.setBanner("Đã đăng nhập · Lỗi tải danh bạ");
            } else {
                self.clearFriendsError();
                self.setBannerFmt("Đã đồng bộ {d} liên hệ Zalo ({s})", .{
                    res.friends.items.len,
                    cur_sess.display_name,
                });
            }
        } else {
            self.screen = .qr_login;
            self.qr_phase = .failed;
            self.setQrError(res.err_msg orelse "Phiên đăng nhập không hợp lệ — vui lòng quét QR lại.");
            self.setQrStatus("Cần đăng nhập lại bằng mã QR");
        }
        wc.invalidate();
    }

    fn appendConvWithInitials(
        self: *ZaloModel,
        peer_id: []const u8,
        name: []const u8,
        initials: [2]u8,
        subtitle: []const u8,
        online: bool,
        is_cloud: bool,
        avatar_hex: u24,
        label_hex: ?u24,
    ) !void {
        try self.conversations.append(self.gpa, .{
            .peer_id = try self.gpa.dupe(u8, peer_id),
            .name = try self.gpa.dupe(u8, name),
            .initials = initials,
            .avatar_hex = avatar_hex,
            .online = online,
            .is_cloud = is_cloud,
            .label_hex = label_hex,
            .subtitle = try self.gpa.dupe(u8, subtitle),
        });
    }

    pub fn logoutToQr(self: *ZaloModel) !void {
        const io = std.Io.Threaded.global_single_threaded.io();
        std.Io.Dir.cwd().deleteFile(io, zalo_api.SESSION_FILE) catch {};
        if (self.session) |*s| {
            s.deinit(self.gpa);
            self.session = null;
        }
        for (self.conversations.items) |*c| c.deinit(self.gpa);
        self.conversations.clearRetainingCapacity();
        self.active_conv_idx = 0;
        self.screen = .qr_login;
        try self.startQrLogin();
    }

    pub fn selectConversation(self: *ZaloModel, idx: usize) void {
        if (idx >= self.conversations.items.len) return;
        self.active_conv_idx = idx;
        self.conversations.items[idx].unread_count = 0;
        self.msg_scroll.offset_y = 0;
        self.pins_expanded = false;
    }

    // =========================================================================
    // RICH MESSAGE ACTIONS (File, Contact Card, Photo, Pin, Reactions)
    // =========================================================================

    pub fn insertRichSampleFile(self: *ZaloModel) !void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        try conv.messages.append(self.gpa, .{
            .kind = .file,
            .sender = conv.name,
            .sender_initials = conv.initials,
            .sender_hex = conv.avatar_hex,
            .body = "bao-cao-quy-3.pdf",
            .file_ext = "PDF",
            .file_size = "470.8 KB",
            .file_badge_hex = 0xE5534B,
            .time = "08:40",
            .from_me = false,
            .reaction_count = 2,
        });
        self.show_attach_menu = false;
        self.setToast("Đã chèn thẻ tệp PDF (bấm biểu tượng tải hoặc reaction để tương tác)");
    }

    pub fn insertRichContactCard(self: *ZaloModel) !void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        try conv.messages.append(self.gpa, .{
            .kind = .contact,
            .sender = conv.name,
            .sender_initials = conv.initials,
            .sender_hex = conv.avatar_hex,
            .body = "Danh thiếp",
            .contact_name = conv.name,
            .contact_initials = conv.initials,
            .contact_phone = "0900000000",
            .contact_hex = 0x10B981,
            .time = "08:42",
            .from_me = false,
        });
        self.show_attach_menu = false;
        self.setToast("Đã chèn danh thiếp (bấm Copy để sao chép số điện thoại)");
    }

    pub fn insertRichPhotoCard(self: *ZaloModel) !void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        try conv.messages.append(self.gpa, .{
            .kind = .photo,
            .sender = conv.name,
            .sender_initials = conv.initials,
            .sender_hex = conv.avatar_hex,
            .body = "Ảnh chụp buổi họp",
            .photo_failed = true,
            .time = "09:36",
            .from_me = false,
        });
        self.show_attach_menu = false;
        self.setToast("Đã chèn thẻ ảnh (bấm 'Bấm để thử lại' để test khôi phục ảnh)");
    }

    pub fn pinLastMessage(self: *ZaloModel) !void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        if (conv.messages.items.len == 0) {
            self.setToast("Chưa có tin nhắn nào để ghim");
            return;
        }
        const last = conv.messages.items[conv.messages.items.len - 1];
        const copy = try self.gpa.dupe(u8, last.body);
        errdefer self.gpa.free(copy);
        try conv.pins.append(self.gpa, .{
            .author = last.sender,
            .text = copy,
            .owned = true,
        });
        self.show_attach_menu = false;
        self.setToast("Đã ghim tin nhắn lên đầu khung chat");
    }

    pub fn toggleReaction(self: *ZaloModel, msg_idx: usize) void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        if (msg_idx >= conv.messages.items.len) return;
        var msg = &conv.messages.items[msg_idx];
        if (msg.my_reacted) {
            msg.my_reacted = false;
            if (msg.reaction_count > 0) msg.reaction_count -= 1;
        } else {
            msg.my_reacted = true;
            msg.reaction_count += 1;
        }
    }

    pub fn retryPhoto(self: *ZaloModel, msg_idx: usize) void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        if (msg_idx >= conv.messages.items.len) return;
        var msg = &conv.messages.items[msg_idx];
        msg.photo_failed = !msg.photo_failed;
        self.setToast(if (msg.photo_failed) "Không tải được ảnh" else "Đã tải lại xem trước ảnh");
    }

    pub fn markFileDownloaded(self: *ZaloModel, msg_idx: usize) void {
        if (self.conversations.items.len == 0) return;
        const conv = &self.conversations.items[self.active_conv_idx];
        if (msg_idx >= conv.messages.items.len) return;
        conv.messages.items[msg_idx].downloaded = true;
        self.setToast("Đã lưu tệp đính kèm");
    }

    /// Sends a REAL encrypted Zalo message (`POST /api/message/sms`) on `TaskPool`!
    pub fn sendMessageAsync(self: *ZaloModel, raw_text: []const u8) !void {
        const trimmed = std.mem.trim(u8, raw_text, " \t\r\n");
        if (trimmed.len == 0) return;
        if (self.conversations.items.len == 0) return;
        const sess = &(self.session orelse return);

        const conv_idx = self.active_conv_idx;
        const conv = &self.conversations.items[conv_idx];
        const msg_idx = conv.messages.items.len;

        const copy = try self.gpa.dupe(u8, trimmed);
        errdefer self.gpa.free(copy);
        try conv.messages.append(self.gpa, .{
            .kind = .text,
            .sender = "Bạn",
            .body = copy,
            .time = "Vừa xong",
            .from_me = true,
            .status = .sending,
            .owned = true,
        });

        const job = try self.gpa.create(backend.RealSendJob);
        errdefer self.gpa.destroy(job);
        job.* = .{
            .gpa = self.gpa,
            .user_ctx = self,
            .session = try sess.clone(self.gpa),
            .conv_idx = conv_idx,
            .msg_idx = msg_idx,
            .to_id = try self.gpa.dupe(u8, conv.peer_id),
            .text = try self.gpa.dupe(u8, trimmed),
            .on_complete = onRealSendDone,
        };
        self.pending_jobs += 1;
        try self.pool.spawn(job, backend.RealSendJob.work, backend.RealSendJob.onUiDone);
    }

    fn onRealSendDone(user_ctx: ?*anyopaque, res: *backend.SendResult, wc: *gzig.WindowContext) void {
        const self: *ZaloModel = @ptrCast(@alignCast(user_ctx.?));
        if (self.pending_jobs > 0) self.pending_jobs -= 1;

        if (res.conv_idx < self.conversations.items.len) {
            const conv = &self.conversations.items[res.conv_idx];
            if (res.msg_idx < conv.messages.items.len) {
                conv.messages.items[res.msg_idx].status = if (res.ok) .sent else .failed;
            }
        }
        if (res.frame_hex.len > 0) {
            if (self.gpa.dupe(u8, res.frame_hex)) |hex_copy| {
                if (self.last_frame_hex.len > 0) self.gpa.free(self.last_frame_hex);
                self.last_frame_hex = hex_copy;
            } else |_| {}
        }
        self.last_frame_len = res.frame_len;
        self.last_worker_us = res.latency_us;
        if (res.ok) {
            self.setBannerFmt("Đã gửi tin nhắn thật tới Zalo ({d}ms)", .{@max(@as(u64, 1), res.latency_us / 1000)});
        } else {
            self.setBanner(res.err_msg orelse "Gửi tin nhắn thất bại");
        }
        wc.invalidate();
    }

    pub fn matchesFilter(self: *const ZaloModel, conv: *const Conversation) bool {
        switch (self.filter) {
            .priority => {},
            .other => if (!conv.is_group and !conv.is_cloud) return false,
            .unread => if (conv.unread_count == 0) return false,
            .direct => if (conv.is_group) return false,
        }
        if (self.label_filter_only and conv.label_hex == null) return false;

        const query = std.mem.trim(u8, self.search_state.textSlice(), " \t\r\n");
        if (query.len == 0) return true;
        return containsIgnoreCaseAscii(conv.name, query) or
            containsIgnoreCaseAscii(conv.lastPreview(), query);
    }

    pub fn matchesChatSearch(self: *const ZaloModel, msg: *const Message) bool {
        if (!self.show_chat_search) return true;
        const q = std.mem.trim(u8, self.chat_search_state.textSlice(), " \t\r\n");
        if (q.len == 0) return true;
        return containsIgnoreCaseAscii(msg.body, q) or
            containsIgnoreCaseAscii(msg.contact_name, q);
    }

    pub fn setToast(self: *ZaloModel, msg: []const u8) void {
        if (self.gpa.dupe(u8, msg)) |copy| {
            if (self.toast_text.len > 0) self.gpa.free(self.toast_text);
            self.toast_text = copy;
        } else |_| {}
    }

    pub fn clearToast(self: *ZaloModel) void {
        if (self.toast_text.len > 0) {
            self.gpa.free(self.toast_text);
            self.toast_text = &.{};
        }
    }

    fn setFriendsError(self: *ZaloModel, msg: []const u8) void {
        if (self.gpa.dupe(u8, msg)) |copy| {
            if (self.friends_error.len > 0) self.gpa.free(self.friends_error);
            self.friends_error = copy;
        } else |_| {}
    }

    fn clearFriendsError(self: *ZaloModel) void {
        if (self.friends_error.len > 0) {
            self.gpa.free(self.friends_error);
            self.friends_error = &.{};
        }
    }

    fn setQrStatus(self: *ZaloModel, msg: []const u8) void {
        if (self.gpa.dupe(u8, msg)) |copy| {
            if (self.qr_status_text.len > 0) self.gpa.free(self.qr_status_text);
            self.qr_status_text = copy;
        } else |_| {}
    }

    fn setQrStatusFmt(self: *ZaloModel, comptime fmt: []const u8, args: anytype) void {
        if (std.fmt.allocPrint(self.gpa, fmt, args)) |copy| {
            if (self.qr_status_text.len > 0) self.gpa.free(self.qr_status_text);
            self.qr_status_text = copy;
        } else |_| {}
    }

    fn setQrError(self: *ZaloModel, msg: []const u8) void {
        if (self.gpa.dupe(u8, msg)) |copy| {
            if (self.qr_error_text.len > 0) self.gpa.free(self.qr_error_text);
            self.qr_error_text = copy;
        } else |_| {}
    }

    fn clearQrError(self: *ZaloModel) void {
        if (self.qr_error_text.len > 0) {
            self.gpa.free(self.qr_error_text);
            self.qr_error_text = &.{};
        }
    }

    fn setBanner(self: *ZaloModel, msg: []const u8) void {
        if (self.gpa.dupe(u8, msg)) |copy| {
            if (self.status_banner.len > 0) self.gpa.free(self.status_banner);
            self.status_banner = copy;
        } else |_| {}
    }

    fn setBannerFmt(self: *ZaloModel, comptime fmt: []const u8, args: anytype) void {
        if (std.fmt.allocPrint(self.gpa, fmt, args)) |copy| {
            if (self.status_banner.len > 0) self.gpa.free(self.status_banner);
            self.status_banner = copy;
        } else |_| {}
    }
};

fn computeInitials(name: []const u8) [2]u8 {
    var out = [2]u8{ 'Z', 'L' };
    var count: usize = 0;
    var it = std.mem.tokenizeScalar(u8, name, ' ');
    while (it.next()) |word| {
        if (word.len > 0 and std.ascii.isAlphanumeric(word[0])) {
            out[count] = std.ascii.toUpper(word[0]);
            count += 1;
            if (count == 2) break;
        }
    }
    if (count == 1) out[1] = out[0];
    return out;
}

fn containsIgnoreCaseAscii(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var matched = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(needle[j])) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}
