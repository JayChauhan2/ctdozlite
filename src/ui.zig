//! Full Zalo PC desktop UI in GZig matching the ctdozlite reference screenshot:
//! - Custom frameless 38px titlebar (drag, double-click max, min/max/close)
//! - 56px Left Nav Rail (User Avatar, Messages, Cloud Files, Contacts, QR/Scan, Theme, Tools/Guard)
//! - 300px Sidebar (Borderless Search + Bell + Plus, underlined 4-tab filter `Ưu tiên | Khác | Chưa đọc | 1-1`
//!   + Tag/Filter icons, Connecting amber strip, flat conversation rows with online dot & label tag)
//! - Right Chat Workspace (6-icon header toolbar, collapsible Pinned Message bar `+N ghim ▾`,
//!   inline message search, rich variable-height cards: Text, PDF/File with Download & Reaction pill,
//!   Contact Card with Clipboard Copy + Message/Profile buttons, Photo Card with retryable error state
//!   + caption, Composer bar with `...` attach menu + Emoji + Quick Like/Send, and Right Info Drawer).

const std = @import("std");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");
const model_mod = @import("model.zig");

const ZaloModel = model_mod.ZaloModel;
const Message = model_mod.Message;
const ElementId = gzig.ElementId;
const WindowContext = gzig.WindowContext;
const AnyElement = gzig.AnyElement;
const Rgba = gzig.Rgba;

const ZALO_BLUE = Rgba.fromHex(0x0068FF);
const ZALO_BLUE_DARK = Rgba.fromHex(0x0055D4);
const DARK_PRIMARY = Rgba.fromHex(0x2563EB);
const DARK_PRIMARY_HOVER = Rgba.fromHex(0x60A5FA);
const BADGE_RED = Rgba.fromHex(0xDC2626);
const BADGE_RED_HOVER = Rgba.fromHex(0xB91C1C);
const WARN_AMBER = Rgba.fromHex(0xD97706);

const TITLEBAR_H: f32 = 38.0;

const CtdoPalette = struct {
    rail_bg: Rgba,
    sidebar_bg: Rgba,
    canvas_bg: Rgba,
    elevated_bg: Rgba,
    hover_bg: Rgba,
    selected_bg: Rgba,
    input_bg: Rgba,
    border: Rgba,
    text_primary: Rgba,
    text_muted: Rgba,
    primary: Rgba,
    primary_hover: Rgba,
    online: Rgba,
    bubble_out_bg: Rgba,
    bubble_out_text: Rgba,
    bubble_out_meta: Rgba,
    bubble_in_bg: Rgba,
    bubble_in_border: Rgba,

    fn forMode(is_dark: bool) CtdoPalette {
        return if (is_dark) .{
            .rail_bg = Rgba.fromHex(0x16191D),
            .sidebar_bg = Rgba.fromHex(0x22262B),
            .canvas_bg = Rgba.fromHex(0x1D2025),
            .elevated_bg = Rgba.fromHex(0x282D33),
            .hover_bg = Rgba.fromHex(0x2E333A),
            .selected_bg = Rgba.fromHex(0x1F344D),
            .input_bg = Rgba.fromHex(0x1A1D22),
            .border = Rgba.fromHex(0x323840),
            .text_primary = Rgba.fromHex(0xE6E9EE),
            .text_muted = Rgba.fromHex(0x8E96A4),
            .primary = DARK_PRIMARY,
            .primary_hover = DARK_PRIMARY_HOVER,
            .online = Rgba.fromHex(0x4ADE80),
            .bubble_out_bg = Rgba.fromHex(0x1F344D),
            .bubble_out_text = Rgba.fromHex(0xEBF0F6),
            .bubble_out_meta = Rgba.fromHex(0x9DB2CC),
            .bubble_in_bg = Rgba.fromHex(0x262B31),
            .bubble_in_border = Rgba.fromHex(0x343A42),
        } else .{
            .rail_bg = ZALO_BLUE,
            .sidebar_bg = Rgba.fromHex(0xF8FAFC),
            .canvas_bg = Rgba.fromHex(0xEBF0F7),
            .elevated_bg = Rgba.fromHex(0xFFFFFF),
            .hover_bg = Rgba.fromHex(0xEDF2F7),
            .selected_bg = Rgba.fromHex(0xE5F1FF),
            .input_bg = Rgba.fromHex(0xFFFFFF),
            .border = Rgba.fromHex(0xCBD5E1),
            .text_primary = Rgba.fromHex(0x0F172A),
            .text_muted = Rgba.fromHex(0x5C6470),
            .primary = ZALO_BLUE,
            .primary_hover = ZALO_BLUE_DARK,
            .online = Rgba.fromHex(0x047857),
            .bubble_out_bg = Rgba.fromHex(0xE5EFFF),
            .bubble_out_text = Rgba.fromHex(0x0F172A),
            .bubble_out_meta = Rgba.fromHex(0x435875),
            .bubble_in_bg = Rgba.fromHex(0xFFFFFF),
            .bubble_in_border = Rgba.fromHex(0xD8E0EC),
        };
    }
};

const ConvClickCtx = struct {
    model: *ZaloModel,
    idx: usize,
    fn onClick(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const ConvClickCtx = @ptrCast(@alignCast(raw.?));
        ctx.model.selectConversation(ctx.idx);
        wc.invalidate();
    }
};

const MsgActionCtx = struct {
    model: *ZaloModel,
    msg_idx: usize,
    text: []const u8 = "",

    fn onReact(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const MsgActionCtx = @ptrCast(@alignCast(raw.?));
        ctx.model.toggleReaction(ctx.msg_idx);
        wc.invalidate();
    }
    fn onDownload(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const MsgActionCtx = @ptrCast(@alignCast(raw.?));
        ctx.model.markFileDownloaded(ctx.msg_idx);
        wc.invalidate();
    }
    fn onRetryPhoto(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const MsgActionCtx = @ptrCast(@alignCast(raw.?));
        ctx.model.retryPhoto(ctx.msg_idx);
        wc.invalidate();
    }
    fn onCopyPhone(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const MsgActionCtx = @ptrCast(@alignCast(raw.?));
        wc.window.setClipboardText(ctx.text) catch {};
        ctx.model.setToast("Đã sao chép số điện thoại vào clipboard");
        wc.invalidate();
    }
};

const FilterClickCtx = struct {
    model: *ZaloModel,
    tab: model_mod.FilterTab,
    fn onClick(raw: ?*anyopaque, wc: *WindowContext) void {
        const ctx: *const FilterClickCtx = @ptrCast(@alignCast(raw.?));
        ctx.model.filter = ctx.tab;
        wc.invalidate();
    }
};

const Handlers = struct {
    fn onToggleTheme(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.is_dark = !m.is_dark;
        wc.invalidate();
    }
    fn onToggleInspector(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_inspector = !m.show_inspector;
        m.show_attach_menu = false;
        wc.invalidate();
    }
    fn onToggleInfoPanel(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_info_panel = !m.show_info_panel;
        wc.invalidate();
    }
    fn onToggleChatSearch(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_chat_search = !m.show_chat_search;
        if (!m.show_chat_search) m.chat_search_state.setText("") catch {};
        wc.invalidate();
    }
    fn onToggleAttachMenu(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_attach_menu = !m.show_attach_menu;
        wc.invalidate();
    }
    fn onTogglePins(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.pins_expanded = !m.pins_expanded;
        wc.invalidate();
    }
    fn onToggleMute(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.muted_notifications = !m.muted_notifications;
        m.setToast(if (m.muted_notifications) "Đã tắt âm thông báo" else "Đã bật thông báo");
        wc.invalidate();
    }
    fn onToggleLabelFilter(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.label_filter_only = !m.label_filter_only;
        wc.invalidate();
    }
    fn onOpenSettings(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_logout_modal = false;
        m.show_settings_modal = !m.show_settings_modal;
        wc.invalidate();
    }
    fn onCloseSettings(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_settings_modal = false;
        wc.invalidate();
    }
    fn onNavMessages(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.nav = .messages;
        m.show_settings_modal = false;
        wc.invalidate();
    }
    fn onNavFiles(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.nav = .files;
        m.show_info_panel = true;
        wc.invalidate();
    }
    fn onNavContacts(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.nav = .contacts;
        m.refreshFriends() catch {};
        wc.invalidate();
    }
    fn onRequestLogout(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_settings_modal = false;
        m.show_logout_modal = true;
        wc.invalidate();
    }
    fn onCancelLogout(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_logout_modal = false;
        wc.invalidate();
    }
    fn onConfirmLogout(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_logout_modal = false;
        m.logoutToQr() catch {};
        wc.invalidate();
    }
    fn onRefreshQr(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.startQrLogin() catch {};
        wc.invalidate();
    }
    fn onRefreshFriends(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.refreshFriends() catch {};
        wc.invalidate();
    }
    fn onSend(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        const txt = std.mem.trim(u8, m.composer_state.textSlice(), " \t\r\n");
        if (txt.len == 0) {
            // Quick Like 👍 when composer is empty (matches Zalo PC!)
            m.sendMessageAsync("👍") catch return;
        } else {
            m.sendMessageAsync(txt) catch return;
            m.composer_state.setText("") catch {};
        }
        wc.invalidate();
    }
    fn onInsertFile(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.insertRichSampleFile() catch {};
        wc.invalidate();
    }
    fn onInsertContact(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.insertRichContactCard() catch {};
        wc.invalidate();
    }
    fn onInsertPhoto(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.insertRichPhotoCard() catch {};
        wc.invalidate();
    }
    fn onPinLast(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.pinLastMessage() catch {};
        wc.invalidate();
    }
    fn onVoiceCall(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.setToast("Gọi thoại Zalo (đang chờ kết nối WebRTC signaling)");
        wc.invalidate();
    }
    fn onVideoCall(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.setToast("Gọi video Zalo (đang chờ kết nối WebRTC signaling)");
        wc.invalidate();
    }
    fn onClearToast(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.clearToast();
        wc.invalidate();
    }
    fn onToggleTyping(raw: ?*anyopaque, checked: bool, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.privacy.block_typing = checked;
        wc.invalidate();
    }
    fn onToggleDelivered(raw: ?*anyopaque, checked: bool, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.privacy.block_delivered = checked;
        wc.invalidate();
    }
    fn onToggleSeen(raw: ?*anyopaque, checked: bool, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.privacy.block_seen = checked;
        wc.invalidate();
    }
    fn onTitlebarMouseDown(
        raw: ?*anyopaque,
        ev: *const gzig.PlatformEvent,
        _: *gzig.event.EventContext,
        wc: *WindowContext,
    ) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        if (ev.* != .mouse_down or ev.mouse_down.button != .left) return;
        if (ev.mouse_down.click_count >= 2) {
            m.chrome.toggleMaximize();
            wc.invalidate();
        } else {
            m.chrome.beginDrag();
        }
    }
    fn onWinMinimize(raw: ?*anyopaque, _: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.chrome.minimize();
    }
    fn onWinMaximize(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.chrome.toggleMaximize();
        wc.invalidate();
    }
    fn onWinClose(raw: ?*anyopaque, _: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.chrome.close();
    }
    fn onGlobalKey(raw: ?*anyopaque, ev: *const gzig.PlatformEvent, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        if (ev.* != .key_down or ev.key_down.repeat) return;
        const k = ev.key_down;
        if (k.key == .escape) {
            m.show_settings_modal = false;
            m.show_logout_modal = false;
            m.show_attach_menu = false;
            m.show_chat_search = false;
            wc.invalidate();
            return;
        }
        if (k.key == .enter and !k.modifiers.shift and m.screen == .authenticated) {
            if (wc.focus.focused()) |fid| {
                if (fid.value == m.composer_state.focus_handle.id.value) {
                    onSend(m, wc);
                }
            }
        }
    }
};

fn truncateUtf8(arena: std.mem.Allocator, s: []const u8, max_chars: usize) ![]const u8 {
    var count: usize = 0;
    var byte_pos: usize = 0;
    while (byte_pos < s.len) {
        if (count >= max_chars) {
            return std.fmt.allocPrint(arena, "{s}...", .{s[0..byte_pos]});
        }
        const seq_len = std.unicode.utf8ByteSequenceLength(s[byte_pos]) catch 1;
        byte_pos = @min(byte_pos + seq_len, s.len);
        count += 1;
    }
    return s;
}

fn toolbarIcon(
    arena: std.mem.Allocator,
    elem_id: ElementId,
    img_data: gzig.ImageData,
    size_px: f32,
    icon_px: f32,
    active: bool,
    p: CtdoPalette,
    ctx: ?*anyopaque,
    cb: *const fn (?*anyopaque, *WindowContext) void,
) !*gzig.Div {
    const btn = try gzig.div(arena);
    _ = btn.id(elem_id)
        .w(size_px)
        .h(size_px)
        .rounded(8)
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .bg(if (active) p.selected_bg else Rgba.transparent)
        .hoverBg(if (active) p.selected_bg else p.hover_bg)
        .onClick(ctx, cb);
    const ic = try gzig.image(arena, img_data);
    _ = ic.size(icon_px).tint(if (active) p.primary_hover else p.text_muted);
    _ = try btn.child(ic);
    return btn;
}

fn railIcon(
    arena: std.mem.Allocator,
    elem_id: ElementId,
    img_data: gzig.ImageData,
    active: bool,
    is_dark: bool,
    fh: gzig.FocusHandle,
    ctx: ?*anyopaque,
    cb: *const fn (?*anyopaque, *WindowContext) void,
) !*gzig.Div {
    const btn = try gzig.div(arena);
    const active_bg = if (is_dark) Rgba.fromHex(0x28364A) else Rgba.white.withAlpha(0.24);
    const hover_bg = if (is_dark) Rgba.fromHex(0x232830) else Rgba.white.withAlpha(0.14);
    const tint = if (active) Rgba.white else Rgba.white.withAlpha(if (is_dark) 0.65 else 0.78);
    _ = btn.id(elem_id)
        .w(40)
        .h(40)
        .rounded(20)
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .bg(if (active) active_bg else Rgba.transparent)
        .hoverBg(if (active) active_bg else hover_bg)
        .focusable(fh, "RailBtn")
        .focusBorder(Rgba.white.withAlpha(0.6))
        .onClick(ctx, cb);
    const ic = try gzig.image(arena, img_data);
    _ = ic.size(19).tint(tint);
    _ = try btn.child(ic);
    return btn;
}

/// Custom 38px frameless titlebar.
fn renderCustomTitleBar(m: *ZaloModel, arena: std.mem.Allocator, p: CtdoPalette) !*gzig.Div {
    const bar = try gzig.div(arena);
    _ = bar.row()
        .wFull()
        .h(TITLEBAR_H)
        .itemsCenter()
        .justifyBetween()
        .bg(p.rail_bg);
    bar.style.border_widths = .{ .bottom = 1 };
    bar.style.border_color = p.border;

    const drag_zone = try gzig.div(arena);
    _ = drag_zone.id(ElementId.fromSlice("win-drag"))
        .row()
        .grow(1)
        .hFull()
        .px(12)
        .gap(8)
        .itemsCenter()
        .onMouseDown(m, Handlers.onTitlebarMouseDown);

    const emblem = try gzig.div(arena);
    _ = emblem.w(20).h(20).rounded(5).justifyCenter().itemsCenter().bg(p.primary);
    const em_ic = try gzig.image(arena, m.icons.chat);
    _ = em_ic.size(12).tint(Rgba.white);
    _ = try emblem.child(em_ic);
    _ = try drag_zone.child(emblem);

    const title_lbl = try gzig.text(arena, "ctdozlite");
    _ = title_lbl.fontSize(12).weight(.bold).color(if (m.is_dark) p.text_primary else Rgba.white).shrink0();
    _ = try drag_zone.child(title_lbl);

    const gzig_pill = try gzig.div(arena);
    _ = gzig_pill.px(6).py(2).rounded(4).bg(if (m.is_dark) p.primary.withAlpha(0.18) else Rgba.white.withAlpha(0.20));
    const gzig_txt = try gzig.text(arena, "GZig");
    _ = gzig_txt.fontSize(10).weight(.bold).color(if (m.is_dark) DARK_PRIMARY_HOVER else Rgba.white).shrink0();
    _ = try gzig_pill.child(gzig_txt);
    _ = try drag_zone.child(gzig_pill);

    const ctx_label: []const u8 = if (m.screen == .authenticated)
        (if (m.session) |s| s.display_name else "Zalo PC")
    else
        "Đăng nhập QR";
    const sep_dot = try gzig.text(arena, "·");
    _ = sep_dot.fontSize(12).color(if (m.is_dark) p.text_muted.withAlpha(0.5) else Rgba.white.withAlpha(0.5)).shrink0();
    _ = try drag_zone.child(sep_dot);
    const ctx_txt = try gzig.text(arena, ctx_label);
    _ = ctx_txt.fontSize(12).color(if (m.is_dark) p.text_muted.withAlpha(0.70) else Rgba.white.withAlpha(0.85)).shrink0();
    _ = try drag_zone.child(ctx_txt);
    _ = try bar.child(drag_zone);

    const controls = try gzig.div(arena);
    _ = controls.row().hFull().itemsCenter();
    const ctrl_tint = if (m.is_dark) p.text_muted else Rgba.white.withAlpha(0.85);
    const ctrl_hover = if (m.is_dark) p.hover_bg else Rgba.white.withAlpha(0.15);

    const btn_min = try gzig.div(arena);
    _ = btn_min.id(ElementId.fromSlice("win-min")).w(44).hFull().justifyCenter().itemsCenter().cursor(.hand).hoverBg(ctrl_hover).onClick(m, Handlers.onWinMinimize);
    const ic_min = try gzig.image(arena, m.icons.win_min);
    _ = ic_min.size(13).tint(ctrl_tint);
    _ = try btn_min.child(ic_min);
    _ = try controls.child(btn_min);

    const btn_max = try gzig.div(arena);
    _ = btn_max.id(ElementId.fromSlice("win-max")).w(44).hFull().justifyCenter().itemsCenter().cursor(.hand).hoverBg(ctrl_hover).onClick(m, Handlers.onWinMaximize);
    const ic_max = try gzig.image(arena, m.icons.win_max);
    _ = ic_max.size(12).tint(ctrl_tint);
    _ = try btn_max.child(ic_max);
    _ = try controls.child(btn_max);

    const btn_close = try gzig.div(arena);
    _ = btn_close.id(ElementId.fromSlice("win-close")).w(50).hFull().justifyCenter().itemsCenter().cursor(.hand).hoverBg(Rgba.fromHex(0xE81123)).onClick(m, Handlers.onWinClose);
    const ic_close = try gzig.image(arena, m.icons.win_close);
    _ = ic_close.size(13).tint(if (m.is_dark) p.text_primary else Rgba.white);
    _ = try btn_close.child(ic_close);
    _ = try controls.child(btn_close);

    _ = try bar.child(controls);
    return bar;
}

pub fn renderApp(m: *ZaloModel, wc: *WindowContext) !AnyElement {
    try wc.registerKeyListener(.{
        .focus_id = m.composer_state.focus_handle.id,
        .ctx = m,
        .on_event = Handlers.onGlobalKey,
    });
    if (wc.focus.focused()) |fid| {
        if (fid.value != m.composer_state.focus_handle.id.value) {
            try wc.registerKeyListener(.{
                .focus_id = fid,
                .ctx = m,
                .on_event = Handlers.onGlobalKey,
            });
        }
    }
    return switch (m.screen) {
        .qr_login => renderQrLoginScreen(m, wc),
        .authenticated => renderChatWorkspace(m, wc),
    };
}

// =============================================================================
// 1. REAL ZALO QR LOGIN SCREEN
// =============================================================================

fn renderQrLoginScreen(m: *ZaloModel, wc: *WindowContext) !AnyElement {
    const arena = wc.arena();
    const t = m.currentTheme();
    const p = CtdoPalette.forMode(m.is_dark);
    const sz = wc.logicalSize();

    const root = try gzig.div(arena);
    _ = root.col().w(sz.width).h(sz.height).bg(p.canvas_bg);
    _ = try root.child(try renderCustomTitleBar(m, arena, p));

    const center_wrap = try gzig.div(arena);
    _ = center_wrap.col().wFull().grow(1).justifyCenter().itemsCenter().p(20);

    const card = try gzig.div(arena);
    _ = card.col()
        .w(430)
        .p(28)
        .gap(16)
        .itemsCenter()
        .rounded(16)
        .bg(p.sidebar_bg)
        .border(1, p.border);

    const title = try gzig.text(arena, "Đăng nhập Zalo bằng mã QR");
    _ = title.fontSize(20).weight(.bold).color(p.text_primary).shrink0();
    _ = try card.child(title);

    const subtitle = try gzig.text(arena, "Quét trực tiếp từ ứng dụng Zalo trên điện thoại");
    _ = subtitle.fontSize(13).color(p.text_muted).shrink0();
    _ = try card.child(subtitle);

    const qr_frame = try gzig.div(arena);
    _ = qr_frame.col()
        .w(244)
        .h(244)
        .p(12)
        .justifyCenter()
        .itemsCenter()
        .rounded(14)
        .bg(Rgba.white)
        .border(2, switch (m.qr_phase) {
            .scanned, .syncing => p.online,
            .failed => BADGE_RED,
            else => p.primary.withAlpha(0.35),
        });

    if (m.qr_ticket) |ticket| {
        const qr_img = try gzig.image(arena, ticket.qr_image);
        _ = qr_img.size(216).fit(.contain);
        _ = try qr_frame.child(qr_img);
    } else if (m.qr_phase == .loading) {
        const loading_lbl = try gzig.text(arena, "Đang tải mã QR...");
        _ = loading_lbl.fontSize(14).weight(.bold).color(ZALO_BLUE).shrink0();
        _ = try qr_frame.child(loading_lbl);
    } else {
        const empty_lbl = try gzig.text(arena, "Chưa có mã QR");
        _ = empty_lbl.fontSize(13).color(Rgba.fromHex(0x475569)).shrink0();
        _ = try qr_frame.child(empty_lbl);
    }
    _ = try card.child(qr_frame);

    const status_color = switch (m.qr_phase) {
        .scanned, .syncing => p.online,
        .failed => BADGE_RED,
        .loading => WARN_AMBER,
        else => DARK_PRIMARY_HOVER,
    };
    const status_box = try gzig.div(arena);
    _ = status_box.wFull().px(12).py(8).rounded(8).justifyCenter().itemsCenter().bg(status_color.withAlpha(0.12));
    const st_txt = try gzig.text(arena, if (m.qr_status_text.len > 0) m.qr_status_text else "Sẵn sàng");
    _ = st_txt.fontSize(12).weight(.bold).color(status_color).wrap(true);
    _ = try status_box.child(st_txt);
    _ = try card.child(status_box);

    if (m.qr_error_text.len > 0) {
        const err_txt = try gzig.text(arena, m.qr_error_text);
        _ = err_txt.fontSize(12).color(BADGE_RED).wrap(true);
        _ = try card.child(err_txt);
    }

    const refresh_btn = try gzig.button(arena, ElementId.fromSlice("qr-refresh"), "Tạo mã QR mới");
    _ = refresh_btn.theme(t).active(true).paddingXY(20, 8).focusHandle(m.refresh_qr_fh).onClick(m, Handlers.onRefreshQr);
    _ = try card.child(try refresh_btn.intoAny());

    _ = try center_wrap.child(card);
    _ = try root.child(center_wrap);

    try appendSettingsModal(root, m, arena, t, p);
    return try root.intoAny();
}

// =============================================================================
// 2. FULL ZALO PC WORKSPACE (MATCHING REFERENCE SCREENSHOT)
// =============================================================================

fn renderRichMessage(m: *ZaloModel, msg: *const Message, idx: usize, arena: std.mem.Allocator, p: CtdoPalette) !*gzig.Div {
    const outer = try gzig.div(arena);
    _ = outer.id(ElementId.fromSlice("z-msg").combine(idx))
        .row()
        .wFull()
        .px(18)
        .py(5)
        .gap(10);

    if (msg.from_me) {
        const sp = try gzig.div(arena);
        _ = sp.grow(1);
        _ = try outer.child(sp);
    } else {
        // Incoming sender circular avatar
        const av = try gzig.div(arena);
        _ = av.w(32).h(32).rounded(16).justifyCenter().itemsCenter().bg(Rgba.fromHex(msg.sender_hex));
        const av_t = try gzig.text(arena, msg.sender_initials[0..]);
        _ = av_t.fontSize(11).weight(.bold).color(Rgba.white).shrink0();
        _ = try av.child(av_t);
        _ = try outer.child(av);
    }

    const col = try gzig.div(arena);
    _ = col.col().gap(4);

    switch (msg.kind) {
        .text => {
            const bubble = try gzig.div(arena);
            _ = bubble.col()
                .maxW(520)
                .px(13)
                .py(9)
                .gap(3)
                .rounded(12)
                .overflowHidden()
                .bg(if (msg.from_me) p.bubble_out_bg else p.bubble_in_bg)
                .border(1, if (msg.from_me) p.primary.withAlpha(0.35) else p.bubble_in_border);

            const body_lbl = try gzig.text(arena, msg.body);
            _ = body_lbl.fontSize(13.5).color(if (msg.from_me) p.bubble_out_text else p.text_primary).wrap(true);
            _ = try bubble.child(body_lbl);
            _ = try col.child(bubble);
        },
        .file => {
            // PDF / File Attachment Card (matches `bao-cao-quy-3.pdf · 470.8 KB`)
            const card = try gzig.div(arena);
            _ = card.col()
                .w(290)
                .p(12)
                .gap(8)
                .rounded(12)
                .bg(p.bubble_in_bg)
                .border(1, p.bubble_in_border);

            const top = try gzig.div(arena);
            _ = top.row().wFull().gap(10).itemsCenter();

            const fbadge = try gzig.div(arena);
            _ = fbadge.w(40).h(44).rounded(8).justifyCenter().itemsCenter().bg(Rgba.fromHex(msg.file_badge_hex));
            const fext = try gzig.text(arena, msg.file_ext);
            _ = fext.fontSize(11).weight(.bold).color(Rgba.white).shrink0();
            _ = try fbadge.child(fext);
            _ = try top.child(fbadge);

            const finfo = try gzig.div(arena);
            _ = finfo.col().grow(1).gap(2).overflowHidden();
            const fname = try gzig.text(arena, msg.body);
            _ = fname.fontSize(13).weight(.bold).color(p.text_primary).shrink0();
            _ = try finfo.child(fname);
            const fsize_str = if (msg.downloaded) "Đã tải xuống" else msg.file_size;
            const fsize = try gzig.text(arena, fsize_str);
            _ = fsize.fontSize(11.5).color(if (msg.downloaded) p.online else p.text_muted).shrink0();
            _ = try finfo.child(fsize);
            _ = try top.child(finfo);

            const dctx = try arena.create(MsgActionCtx);
            dctx.* = .{ .model = m, .msg_idx = idx };
            const dl_btn = try toolbarIcon(arena, ElementId.fromSlice("msg-dl").combine(idx), m.icons.download, 30, 16, msg.downloaded, p, dctx, MsgActionCtx.onDownload);
            _ = try top.child(dl_btn);
            _ = try card.child(top);
            _ = try col.child(card);
        },
        .contact => {
            // Contact Card (matches `Fixture Card · 0900000000` with Copy + Message + View profile)
            const card = try gzig.div(arena);
            _ = card.col()
                .w(286)
                .p(14)
                .gap(12)
                .rounded(12)
                .bg(p.bubble_in_bg)
                .border(1, p.bubble_in_border);

            const top = try gzig.div(arena);
            _ = top.row().wFull().gap(10).itemsCenter();

            const cav = try gzig.div(arena);
            _ = cav.w(42).h(42).rounded(21).justifyCenter().itemsCenter().bg(Rgba.fromHex(msg.contact_hex));
            const ci = try gzig.text(arena, msg.contact_initials[0..]);
            _ = ci.fontSize(13).weight(.bold).color(Rgba.white).shrink0();
            _ = try cav.child(ci);
            _ = try top.child(cav);

            const cmeta = try gzig.div(arena);
            _ = cmeta.col().grow(1).gap(2);
            const cn = try gzig.text(arena, msg.contact_name);
            _ = cn.fontSize(13.5).weight(.bold).color(p.text_primary).shrink0();
            _ = try cmeta.child(cn);
            const cp = try gzig.text(arena, msg.contact_phone);
            _ = cp.fontSize(12).color(p.text_muted).shrink0();
            _ = try cmeta.child(cp);
            _ = try top.child(cmeta);

            const copy_ctx = try arena.create(MsgActionCtx);
            copy_ctx.* = .{ .model = m, .msg_idx = idx, .text = msg.contact_phone };
            const copy_btn = try toolbarIcon(arena, ElementId.fromSlice("msg-copy").combine(idx), m.icons.copy, 28, 15, false, p, copy_ctx, MsgActionCtx.onCopyPhone);
            _ = try top.child(copy_btn);
            _ = try card.child(top);

            // Action buttons row: Nhắn tin | Xem hồ sơ
            const actions = try gzig.div(arena);
            _ = actions.row().wFull().gap(8);

            const b_msg = try gzig.div(arena);
            _ = b_msg.id(ElementId.fromSlice("cc-msg").combine(idx))
                .row()
                .grow(1)
                .py(7)
                .gap(6)
                .justifyCenter()
                .itemsCenter()
                .rounded(8)
                .cursor(.hand)
                .bg(p.input_bg)
                .hoverBg(p.hover_bg)
                .border(1, p.border)
                .onClick(m, Handlers.onNavMessages);
            const bm_ic = try gzig.image(arena, m.icons.chat);
            _ = bm_ic.size(13).tint(p.text_primary);
            _ = try b_msg.child(bm_ic);
            const bm_lbl = try gzig.text(arena, "Nhắn tin");
            _ = bm_lbl.fontSize(12).color(p.text_primary).shrink0();
            _ = try b_msg.child(bm_lbl);
            _ = try actions.child(b_msg);

            const b_prof = try gzig.div(arena);
            _ = b_prof.id(ElementId.fromSlice("cc-prof").combine(idx))
                .row()
                .grow(1)
                .py(7)
                .gap(6)
                .justifyCenter()
                .itemsCenter()
                .rounded(8)
                .cursor(.hand)
                .bg(p.input_bg)
                .hoverBg(p.hover_bg)
                .border(1, p.border)
                .onClick(m, Handlers.onToggleInfoPanel);
            const bp_ic = try gzig.image(arena, m.icons.user);
            _ = bp_ic.size(13).tint(p.text_primary);
            _ = try b_prof.child(bp_ic);
            const bp_lbl = try gzig.text(arena, "Xem hồ sơ");
            _ = bp_lbl.fontSize(12).color(p.text_primary).shrink0();
            _ = try b_prof.child(bp_lbl);
            _ = try actions.child(b_prof);

            _ = try card.child(actions);
            _ = try col.child(card);
        },
        .photo => {
            // Photo Card with retryable failed-photo placeholder + caption footer
            const card = try gzig.div(arena);
            _ = card.col()
                .w(248)
                .rounded(12)
                .overflowHidden()
                .bg(p.bubble_in_bg)
                .border(1, p.bubble_in_border);

            const media_box = try gzig.div(arena);
            _ = media_box.col()
                .wFull()
                .h(160)
                .gap(8)
                .justifyCenter()
                .itemsCenter()
                .bg(if (msg.photo_failed) Rgba.fromHex(0x21262D) else Rgba.fromHex(0x1E3A5F));

            const pic_ic = try gzig.image(arena, m.icons.photo);
            _ = pic_ic.size(28).tint(if (msg.photo_failed) p.text_muted else p.online);
            _ = try media_box.child(pic_ic);

            const p_msg = try gzig.text(arena, if (msg.photo_failed) "Không mở được ảnh này" else "Ảnh đã sẵn sàng (1280×720)");
            _ = p_msg.fontSize(12).color(if (msg.photo_failed) p.text_muted else Rgba.white).shrink0();
            _ = try media_box.child(p_msg);

            const rctx = try arena.create(MsgActionCtx);
            rctx.* = .{ .model = m, .msg_idx = idx };
            const retry_lnk = try gzig.div(arena);
            _ = retry_lnk.id(ElementId.fromSlice("ph-retry").combine(idx))
                .px(8)
                .py(3)
                .rounded(4)
                .cursor(.hand)
                .hoverBg(p.hover_bg)
                .onClick(rctx, MsgActionCtx.onRetryPhoto);
            const rl_txt = try gzig.text(arena, if (msg.photo_failed) "Bấm để thử lại" else "Xem lại trạng thái");
            _ = rl_txt.fontSize(11.5).weight(.bold).color(DARK_PRIMARY_HOVER).shrink0();
            _ = try retry_lnk.child(rl_txt);
            _ = try media_box.child(retry_lnk);
            _ = try card.child(media_box);

            if (msg.body.len > 0) {
                const cap = try gzig.div(arena);
                _ = cap.wFull().px(12).py(8).bg(p.bubble_in_bg);
                cap.style.border_widths = .{ .top = 1 };
                cap.style.border_color = p.bubble_in_border;
                const cap_txt = try gzig.text(arena, msg.body);
                _ = cap_txt.fontSize(13).color(p.text_primary).wrap(true);
                _ = try cap.child(cap_txt);
                _ = try card.child(cap);
            }
            _ = try col.child(card);
        },
    }

    // Meta row: Timestamp + Sent status + interactive Reaction pill
    const meta = try gzig.div(arena);
    _ = meta.row().gap(8).itemsCenter();
    const t_lbl = try gzig.text(arena, msg.time);
    _ = t_lbl.fontSize(11).color(p.text_muted).shrink0();
    _ = try meta.child(t_lbl);

    if (msg.from_me) {
        const st_str: []const u8 = switch (msg.status) {
            .sending => "Đang gửi...",
            .sent => "Đã gửi",
            .failed => "Lỗi gửi",
            .none => "",
        };
        if (st_str.len > 0) {
            const st_l = try gzig.text(arena, st_str);
            _ = st_l.fontSize(11).color(if (msg.status == .failed) BADGE_RED else p.text_muted).shrink0();
            _ = try meta.child(st_l);
        }
    }

    // Interactive Reaction Pill (click to toggle reaction count!)
    const react_ctx = try arena.create(MsgActionCtx);
    react_ctx.* = .{ .model = m, .msg_idx = idx };
    const r_pill = try gzig.div(arena);
    _ = r_pill.id(ElementId.fromSlice("msg-react").combine(idx))
        .row()
        .px(7)
        .py(2)
        .gap(4)
        .rounded(11)
        .itemsCenter()
        .cursor(.hand)
        .bg(if (msg.my_reacted) p.selected_bg else p.elevated_bg)
        .hoverBg(p.hover_bg)
        .border(1, if (msg.my_reacted) p.primary.withAlpha(0.5) else p.border)
        .onClick(react_ctx, MsgActionCtx.onReact);
    const r_ic = try gzig.image(arena, m.icons.thumb_up);
    _ = r_ic.size(11).tint(if (msg.my_reacted) DARK_PRIMARY_HOVER else WARN_AMBER);
    _ = try r_pill.child(r_ic);
    const r_str = try std.fmt.allocPrint(arena, "{d}", .{msg.reaction_count});
    const r_txt = try gzig.text(arena, if (msg.reaction_count > 0) r_str else "+");
    _ = r_txt.fontSize(10.5).weight(.bold).color(p.text_primary).shrink0();
    _ = try r_pill.child(r_txt);
    _ = try meta.child(r_pill);

    _ = try col.child(meta);
    _ = try outer.child(col);
    return outer;
}

fn renderChatWorkspace(m: *ZaloModel, wc: *WindowContext) !AnyElement {
    const arena = wc.arena();
    const t = m.currentTheme();
    const p = CtdoPalette.forMode(m.is_dark);
    const sz = wc.logicalSize();

    // Borderless Theme for single-frame inputs
    const borderless_t = try arena.create(gzig.Theme);
    borderless_t.* = t.*;
    borderless_t.bg = Rgba.transparent;
    borderless_t.surface = Rgba.transparent;
    borderless_t.border = Rgba.transparent;
    borderless_t.accent = Rgba.transparent;

    const frame = try gzig.div(arena);
    _ = frame.col().w(sz.width).h(sz.height).bg(p.canvas_bg);
    _ = try frame.child(try renderCustomTitleBar(m, arena, p));

    const root = try gzig.div(arena);
    _ = root.row().wFull().grow(1).bg(p.canvas_bg);

    // Track hover tooltip on left rail
    var tooltip_text: ?[]const u8 = null;
    var tooltip_y: f32 = 0;
    if (!m.show_settings_modal and !m.show_logout_modal and wc.mouse_pos.x >= 6 and wc.mouse_pos.x <= 52) {
        const my = wc.mouse_pos.y - TITLEBAR_H;
        if (my >= 12 and my <= 54) {
            tooltip_text = "Tài khoản & Privacy Guard";
            tooltip_y = TITLEBAR_H + 20;
        } else if (my >= 64 and my <= 104) {
            tooltip_text = "Tin nhắn";
            tooltip_y = TITLEBAR_H + 72;
        } else if (my >= 114 and my <= 154) {
            tooltip_text = "Tệp & Thông tin hội thoại";
            tooltip_y = TITLEBAR_H + 122;
        } else if (my >= 164 and my <= 204) {
            tooltip_text = "Tải lại danh bạ Zalo";
            tooltip_y = TITLEBAR_H + 172;
        } else if (my >= 214 and my <= 254) {
            tooltip_text = "Đăng nhập QR / Đăng xuất";
            tooltip_y = TITLEBAR_H + 222;
        } else if (my >= sz.height - TITLEBAR_H - 108 and my <= sz.height - TITLEBAR_H - 64) {
            tooltip_text = if (m.is_dark) "Chuyển giao diện Sáng" else "Chuyển giao diện Tối";
            tooltip_y = @max(220, sz.height - 96);
        } else if (my >= sz.height - TITLEBAR_H - 54 and my <= sz.height - TITLEBAR_H - 10) {
            tooltip_text = "Công cụ & Kiểm tra giao thức";
            tooltip_y = @max(260, sz.height - 46);
        }
    }

    // =========================================================================
    // 1. LEFT NAV RAIL (56px, exact reference layout)
    // =========================================================================
    const rail = try gzig.div(arena);
    _ = rail.col().w(56).hFull().py(14).itemsCenter().justifyBetween().bg(p.rail_bg);
    if (m.is_dark) {
        rail.style.border_widths = .{ .right = 1 };
        rail.style.border_color = p.border;
    }

    const rail_top = try gzig.div(arena);
    _ = rail_top.col().gap(10).itemsCenter();

    // Blue User Avatar Circle at top of rail
    const user_av = try gzig.div(arena);
    _ = user_av.id(ElementId.fromSlice("rail-user"))
        .w(38)
        .h(38)
        .rounded(19)
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .bg(ZALO_BLUE)
        .hoverBg(ZALO_BLUE_DARK)
        .focusable(m.rail_fhs[0], "UserAvatar")
        .onClick(m, Handlers.onOpenSettings);
    const ua_ic = try gzig.image(arena, m.icons.user);
    _ = ua_ic.size(19).tint(Rgba.white);
    _ = try user_av.child(ua_ic);
    _ = try rail_top.child(user_av);

    _ = try rail_top.child(try railIcon(arena, ElementId.fromSlice("rail-msg"), m.icons.chat, m.nav == .messages, m.is_dark, m.rail_fhs[1], m, Handlers.onNavMessages));
    _ = try rail_top.child(try railIcon(arena, ElementId.fromSlice("rail-files"), m.icons.folder, m.nav == .files, m.is_dark, m.rail_fhs[2], m, Handlers.onNavFiles));
    _ = try rail_top.child(try railIcon(arena, ElementId.fromSlice("rail-contacts"), m.icons.contacts, m.nav == .contacts, m.is_dark, m.rail_fhs[3], m, Handlers.onNavContacts));
    _ = try rail_top.child(try railIcon(arena, ElementId.fromSlice("rail-qr"), m.icons.qr, m.show_logout_modal, m.is_dark, m.rail_fhs[4], m, Handlers.onRequestLogout));
    _ = try rail.child(rail_top);

    const rail_bot = try gzig.div(arena);
    _ = rail_bot.col().gap(8).itemsCenter();
    _ = try rail_bot.child(try railIcon(arena, ElementId.fromSlice("rail-theme"), if (m.is_dark) m.icons.moon else m.icons.sun, false, m.is_dark, m.rail_fhs[5], m, Handlers.onToggleTheme));
    _ = try rail_bot.child(try railIcon(arena, ElementId.fromSlice("rail-tools"), m.icons.briefcase, m.show_inspector, m.is_dark, m.rail_fhs[6], m, Handlers.onToggleInspector));
    _ = try rail.child(rail_bot);
    _ = try root.child(rail);

    // =========================================================================
    // 2. SIDEBAR (300px, matches reference: Search + Bell + Plus, 4 underlined tabs)
    // =========================================================================
    const sidebar = try gzig.div(arena);
    _ = sidebar.col().w(300).hFull().bg(p.sidebar_bg);
    sidebar.style.border_widths = .{ .right = 1 };
    sidebar.style.border_color = p.border;

    const sb_top = try gzig.div(arena);
    _ = sb_top.col().wFull().px(12).py(10).gap(10);

    // Search + Bell + Plus row
    const search_bar_row = try gzig.div(arena);
    _ = search_bar_row.row().wFull().gap(6).itemsCenter();

    const search_wrap = try gzig.div(arena);
    _ = search_wrap.row()
        .grow(1)
        .px(10)
        .py(2)
        .gap(6)
        .itemsCenter()
        .rounded(8)
        .bg(p.input_bg);
    const s_ic = try gzig.image(arena, m.icons.search);
    _ = s_ic.size(14).tint(p.text_muted);
    _ = try search_wrap.child(s_ic);
    const search_box = try gzig.textInput(arena, ElementId.fromSlice("z-search"), &m.search_state, borderless_t);
    _ = search_box.w(170).h(30).grow(1).fontSize(13).placeholder("Tìm kiếm");
    search_box.style.border_widths = .{};
    search_box.style.padding = .{ .top = 4, .bottom = 4, .left = 2, .right = 4 };
    _ = try search_wrap.child(try search_box.intoAny());
    _ = try search_bar_row.child(search_wrap);

    _ = try search_bar_row.child(try toolbarIcon(arena, ElementId.fromSlice("sb-bell"), m.icons.bell, 30, 16, m.muted_notifications, p, m, Handlers.onToggleMute));
    _ = try search_bar_row.child(try toolbarIcon(arena, ElementId.fromSlice("sb-plus"), m.icons.plus, 30, 16, m.friends_loading, p, m, Handlers.onRefreshFriends));
    _ = try sb_top.child(search_bar_row);

    // Underlined Filter Tabs Row: Ưu tiên | Khác | Chưa đọc | 1-1  + Tag & Filter icons
    const tab_row = try gzig.div(arena);
    _ = tab_row.row().wFull().justifyBetween().itemsCenter();
    tab_row.style.border_widths = .{ .bottom = 1 };
    tab_row.style.border_color = p.border;

    const tabs_left = try gzig.div(arena);
    _ = tabs_left.row().gap(12).itemsCenter();
    const tab_defs = [_]struct { tab: model_mod.FilterTab, label: []const u8 }{
        .{ .tab = .priority, .label = "Ưu tiên" },
        .{ .tab = .other, .label = "Khác" },
        .{ .tab = .unread, .label = "Chưa đọc" },
        .{ .tab = .direct, .label = "1-1" },
    };
    for (tab_defs, 0..) |td, ti| {
        const active = m.filter == td.tab;
        const fctx = try arena.create(FilterClickCtx);
        fctx.* = .{ .model = m, .tab = td.tab };
        const tb = try gzig.div(arena);
        _ = tb.id(ElementId.fromSlice("sb-tab").combine(ti))
            .py(6)
            .cursor(.hand)
            .onClick(fctx, FilterClickCtx.onClick);
        if (active) {
            tb.style.border_widths = .{ .bottom = 2 };
            tb.style.border_color = p.primary;
        }
        const tl = try gzig.text(arena, td.label);
        _ = tl.fontSize(12.5).weight(if (active) .bold else .regular).color(if (active) p.primary_hover else p.text_muted).shrink0();
        _ = try tb.child(tl);
        _ = try tabs_left.child(tb);
    }
    _ = try tab_row.child(tabs_left);

    const tabs_right = try gzig.div(arena);
    _ = tabs_right.row().gap(2).itemsCenter();
    _ = try tabs_right.child(try toolbarIcon(arena, ElementId.fromSlice("sb-tag"), m.icons.tag, 26, 14, m.label_filter_only, p, m, Handlers.onToggleLabelFilter));
    _ = try tabs_right.child(try toolbarIcon(arena, ElementId.fromSlice("sb-flt"), m.icons.filter, 26, 14, false, p, m, Handlers.onRefreshFriends));
    _ = try tab_row.child(tabs_right);
    _ = try sb_top.child(tab_row);

    _ = try sidebar.child(sb_top);

    // Amber connection / sync strip (like "Connecting to server..." in reference)
    if (m.friends_loading or m.friends_error.len > 0) {
        const conn_strip = try gzig.div(arena);
        _ = conn_strip.row()
            .wFull()
            .px(12)
            .py(6)
            .justifyBetween()
            .itemsCenter()
            .bg(Rgba.fromHex(0x4A3810));
        const c_txt = try gzig.text(arena, if (m.friends_loading) "Đang kết nối máy chủ..." else "Lỗi tải danh bạ");
        _ = c_txt.fontSize(11.5).weight(.bold).color(Rgba.fromHex(0xFBBF24)).shrink0();
        _ = try conn_strip.child(c_txt);

        if (m.friends_error.len > 0) {
            const r_lnk = try gzig.div(arena);
            _ = r_lnk.id(ElementId.fromSlice("sb-retry")).px(6).py(2).rounded(4).cursor(.hand).hoverBg(Rgba.white.withAlpha(0.1)).onClick(m, Handlers.onRefreshFriends);
            const r_t = try gzig.text(arena, "Thử lại");
            _ = r_t.fontSize(11).weight(.bold).color(Rgba.white).shrink0();
            _ = try r_lnk.child(r_t);
            _ = try conn_strip.child(r_lnk);
        }
        _ = try sidebar.child(conn_strip);
    }

    // Flat Conversation List
    const conv_sv = try gzig.scrollView(arena, ElementId.fromSlice("z-conv-sv"));
    _ = conv_sv.theme(t).wFull().grow(1).gap(2).state(&m.conv_scroll);

    for (m.conversations.items, 0..) |*conv, idx| {
        if (!m.matchesFilter(conv)) continue;
        const is_active = idx == m.active_conv_idx;
        const cctx = try arena.create(ConvClickCtx);
        cctx.* = .{ .model = m, .idx = idx };

        const item = try gzig.div(arena);
        _ = item.id(ElementId.fromSlice("z-conv").combine(idx))
            .row()
            .wFull()
            .px(12)
            .py(10)
            .gap(10)
            .itemsCenter()
            .rounded(8)
            .cursor(.hand)
            .bg(if (is_active) p.selected_bg else Rgba.transparent)
            .hoverBg(if (is_active) p.selected_bg else p.hover_bg)
            .onClick(cctx, ConvClickCtx.onClick);

        // Avatar with online indicator dot
        const av = try gzig.div(arena);
        _ = av.w(42).h(42).rounded(21).justifyCenter().itemsCenter().bg(Rgba.fromHex(conv.avatar_hex));
        const av_txt = try gzig.text(arena, conv.initials[0..]);
        _ = av_txt.fontSize(13).weight(.bold).color(Rgba.white).shrink0();
        _ = try av.child(av_txt);
        _ = try item.child(av);

        const info = try gzig.div(arena);
        _ = info.col().grow(1).gap(3).overflowHidden();

        const top_line = try gzig.div(arena);
        _ = top_line.row().wFull().justifyBetween().itemsCenter().gap(4);
        const name_trunc = try truncateUtf8(arena, conv.name, 19);
        const name_txt = try gzig.text(arena, name_trunc);
        _ = name_txt.fontSize(13.5).weight(if (is_active) .bold else .regular).color(p.text_primary).shrink0();
        _ = try top_line.child(name_txt);
        const time_txt = try gzig.text(arena, conv.last_time);
        _ = time_txt.fontSize(11).color(p.text_muted).shrink0();
        _ = try top_line.child(time_txt);
        _ = try info.child(top_line);

        const bot_line = try gzig.div(arena);
        _ = bot_line.row().wFull().justifyBetween().itemsCenter().gap(6);
        const prev_trunc = try truncateUtf8(arena, conv.lastPreview(), 24);
        const prev_txt = try gzig.text(arena, prev_trunc);
        _ = prev_txt.fontSize(12).color(p.text_muted).shrink0();
        _ = try bot_line.child(prev_txt);

        if (conv.label_hex) |lh| {
            const t_ic = try gzig.image(arena, m.icons.tag);
            _ = t_ic.size(12).tint(Rgba.fromHex(lh));
            _ = try bot_line.child(t_ic);
        } else if (conv.online and !conv.is_cloud) {
            const on_dot = try gzig.div(arena);
            _ = on_dot.w(8).h(8).rounded(4).bg(p.online);
            _ = try bot_line.child(on_dot);
        }
        _ = try info.child(bot_line);
        _ = try item.child(info);
        _ = try conv_sv.child(item);
    }
    _ = try sidebar.child(try conv_sv.intoAny());
    _ = try root.child(sidebar);

    // =========================================================================
    // 3. RIGHT CHAT WORKSPACE
    // =========================================================================
    const main_pane = try gzig.div(arena);
    _ = main_pane.col().grow(1).hFull().bg(p.canvas_bg);

    if (m.conversations.items.len > 0) {
        const conv = &m.conversations.items[m.active_conv_idx];

        // Chat Header (56px, 6-icon toolbar matching reference)
        const chat_hdr = try gzig.div(arena);
        _ = chat_hdr.row().wFull().h(56).px(16).justifyBetween().itemsCenter().bg(p.sidebar_bg);
        chat_hdr.style.border_widths = .{ .bottom = 1 };
        chat_hdr.style.border_color = p.border;

        const hdr_left = try gzig.div(arena);
        _ = hdr_left.row().gap(10).itemsCenter();
        const hdr_av = try gzig.div(arena);
        _ = hdr_av.w(36).h(36).rounded(18).justifyCenter().itemsCenter().bg(Rgba.fromHex(conv.avatar_hex));
        const hdr_av_txt = try gzig.text(arena, conv.initials[0..]);
        _ = hdr_av_txt.fontSize(12).weight(.bold).color(Rgba.white).shrink0();
        _ = try hdr_av.child(hdr_av_txt);
        _ = try hdr_left.child(hdr_av);

        const hdr_meta = try gzig.div(arena);
        _ = hdr_meta.col().gap(2);
        const hdr_name = try gzig.text(arena, conv.name);
        _ = hdr_name.fontSize(14.5).weight(.bold).color(p.text_primary).shrink0();
        _ = try hdr_meta.child(hdr_name);

        const is_live_online = conv.online and !conv.is_cloud and std.mem.eql(u8, conv.subtitle, "Đang hoạt động");
        const hdr_sub_str = if (is_live_online) "● Đang hoạt động" else conv.subtitle;
        const hdr_sub = try gzig.text(arena, hdr_sub_str);
        _ = hdr_sub.fontSize(11.5).color(if (is_live_online) p.online else p.text_muted).shrink0();
        _ = try hdr_meta.child(hdr_sub);
        _ = try hdr_left.child(hdr_meta);
        _ = try chat_hdr.child(hdr_left);

        // 6-icon header toolbar
        const hdr_tools = try gzig.div(arena);
        _ = hdr_tools.row().gap(4).itemsCenter();
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-add"), m.icons.add_user, 32, 17, false, p, m, Handlers.onInsertContact));
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-board"), m.icons.board, 32, 17, m.pins_expanded, p, m, Handlers.onTogglePins));
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-search"), m.icons.search, 32, 16, m.show_chat_search, p, m, Handlers.onToggleChatSearch));
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-phone"), m.icons.phone, 32, 16, false, p, m, Handlers.onVoiceCall));
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-video"), m.icons.video, 32, 17, false, p, m, Handlers.onVideoCall));
        _ = try hdr_tools.child(try toolbarIcon(arena, ElementId.fromSlice("hdr-panel"), m.icons.panel_right, 32, 17, m.show_info_panel, p, m, Handlers.onToggleInfoPanel));
        _ = try chat_hdr.child(hdr_tools);
        _ = try main_pane.child(chat_hdr);

        // Pinned Message Banner (matches `Message · Fixture Gallery: Fixture pinned note   [+1 pins ▾] ...`)
        if (conv.pins.items.len > 0) {
            const pin_bar = try gzig.div(arena);
            _ = pin_bar.col().wFull().bg(p.sidebar_bg);
            pin_bar.style.border_widths = .{ .bottom = 1 };
            pin_bar.style.border_color = p.border;

            const pin_top = try gzig.div(arena);
            _ = pin_top.row().wFull().px(16).py(8).justifyBetween().itemsCenter().gap(10);

            const pin_left = try gzig.div(arena);
            _ = pin_left.row().grow(1).gap(10).itemsCenter().overflowHidden();
            const pin_ic = try gzig.image(arena, m.icons.chat);
            _ = pin_ic.size(16).tint(p.primary_hover);
            _ = try pin_left.child(pin_ic);

            const pin_texts = try gzig.div(arena);
            _ = pin_texts.col().grow(1).gap(1).overflowHidden();
            const pt_title = try gzig.text(arena, "Tin nhắn ghim");
            _ = pt_title.fontSize(12).weight(.bold).color(p.text_primary).shrink0();
            _ = try pin_texts.child(pt_title);
            const first_pin = conv.pins.items[conv.pins.items.len - 1];
            const pin_preview = try std.fmt.allocPrint(arena, "{s}: {s}", .{ first_pin.author, first_pin.text });
            const pin_trunc = try truncateUtf8(arena, pin_preview, 68);
            const pt_sub = try gzig.text(arena, pin_trunc);
            _ = pt_sub.fontSize(11.5).color(p.text_muted).shrink0();
            _ = try pin_texts.child(pt_sub);
            _ = try pin_left.child(pin_texts);
            _ = try pin_top.child(pin_left);

            const pin_right = try gzig.div(arena);
            _ = pin_right.row().gap(6).itemsCenter();
            const pin_pill = try gzig.div(arena);
            _ = pin_pill.id(ElementId.fromSlice("pin-toggle"))
                .px(10)
                .py(4)
                .rounded(6)
                .cursor(.hand)
                .bg(p.elevated_bg)
                .hoverBg(p.hover_bg)
                .border(1, p.border)
                .onClick(m, Handlers.onTogglePins);
            const pin_cnt = try std.fmt.allocPrint(arena, "+{d} ghim {s}", .{ conv.pins.items.len, if (m.pins_expanded) "▴" else "▾" });
            const pc_t = try gzig.text(arena, pin_cnt);
            _ = pc_t.fontSize(11.5).color(p.text_primary).shrink0();
            _ = try pin_pill.child(pc_t);
            _ = try pin_right.child(pin_pill);
            _ = try pin_top.child(pin_right);
            _ = try pin_bar.child(pin_top);

            if (m.pins_expanded) {
                for (conv.pins.items) |pn| {
                    const prow = try gzig.div(arena);
                    _ = prow.row().wFull().px(42).py(5).gap(6).bg(p.input_bg);
                    const pstr = try std.fmt.allocPrint(arena, "• {s}: {s}", .{ pn.author, pn.text });
                    const p_l = try gzig.text(arena, pstr);
                    _ = p_l.fontSize(11.5).color(p.text_muted).wrap(true);
                    _ = try prow.child(p_l);
                    _ = try pin_bar.child(prow);
                }
            }
            _ = try main_pane.child(pin_bar);
        }

        // Inline Chat Search bar (toggled by header search icon)
        if (m.show_chat_search) {
            const cs_bar = try gzig.div(arena);
            _ = cs_bar.row().wFull().px(16).py(7).gap(8).itemsCenter().bg(p.elevated_bg);
            cs_bar.style.border_widths = .{ .bottom = 1 };
            cs_bar.style.border_color = p.border;
            const cs_ic = try gzig.image(arena, m.icons.search);
            _ = cs_ic.size(14).tint(p.text_muted);
            _ = try cs_bar.child(cs_ic);
            const cs_in = try gzig.textInput(arena, ElementId.fromSlice("chat-search"), &m.chat_search_state, borderless_t);
            _ = cs_in.w(260).h(28).grow(1).fontSize(13).placeholder("Tìm tin nhắn trong hội thoại này... (Esc để đóng)");
            cs_in.style.border_widths = .{};
            _ = try cs_bar.child(try cs_in.intoAny());
            _ = try main_pane.child(cs_bar);
        }

        // Optional Dev Wire Inspector
        if (m.show_inspector) {
            const insp = try gzig.div(arena);
            _ = insp.row().wFull().px(16).py(6).justifyBetween().itemsCenter().bg(Rgba.fromHex(0x131D2E));
            insp.style.border_widths = .{ .bottom = 1 };
            insp.style.border_color = p.primary.withAlpha(0.35);
            const l1 = try std.fmt.allocPrint(arena, "DEV · GPU: {d} draws · Wire: {d}B ({d}us) {s}", .{
                wc.last_stats.draw_calls,
                m.last_frame_len,
                m.last_worker_us,
                m.last_frame_hex,
            });
            const l1_t = try gzig.text(arena, l1);
            _ = l1_t.fontSize(11).color(DARK_PRIMARY_HOVER).shrink0();
            _ = try insp.child(l1_t);
            _ = try main_pane.child(insp);
        }

        // Toast bar (clipboard copy / call / pin feedback)
        if (m.toast_text.len > 0) {
            const toast = try gzig.div(arena);
            _ = toast.row().wFull().px(16).py(6).justifyBetween().itemsCenter().bg(p.selected_bg);
            const tt = try gzig.text(arena, m.toast_text);
            _ = tt.fontSize(12).color(p.text_primary).shrink0();
            _ = try toast.child(tt);
            const td = try gzig.div(arena);
            _ = td.id(ElementId.fromSlice("toast-x")).px(6).py(2).cursor(.hand).onClick(m, Handlers.onClearToast);
            const tx = try gzig.text(arena, "×");
            _ = tx.fontSize(14).color(p.text_muted).shrink0();
            _ = try td.child(tx);
            _ = try toast.child(td);
            _ = try main_pane.child(toast);
        }

        // Rich Message Timeline (ScrollView supporting variable-height Text/File/Contact/Photo cards)
        if (conv.messages.items.len > 0) {
            const msg_sv = try gzig.scrollView(arena, ElementId.fromSlice("z-msg-sv"));
            _ = msg_sv.theme(t).wFull().grow(1).gap(4).state(&m.msg_scroll);
            for (conv.messages.items, 0..) |*msg, midx| {
                if (!m.matchesChatSearch(msg)) continue;
                _ = try msg_sv.child(try renderRichMessage(m, msg, midx, arena, p));
            }
            _ = try main_pane.child(try msg_sv.intoAny());
        } else {
            const empty_box = try gzig.div(arena);
            _ = empty_box.col().wFull().grow(1).justifyCenter().itemsCenter().gap(10).p(24);
            const em_icon_wrap = try gzig.div(arena);
            _ = em_icon_wrap.w(54).h(54).rounded(27).justifyCenter().itemsCenter().bg(p.primary.withAlpha(0.12));
            const em_ic = try gzig.image(arena, m.icons.chat);
            _ = em_ic.size(26).tint(p.primary_hover);
            _ = try em_icon_wrap.child(em_ic);
            _ = try empty_box.child(em_icon_wrap);

            const em_title = try std.fmt.allocPrint(arena, "Bắt đầu trò chuyện với {s}", .{conv.name});
            const em_t = try gzig.text(arena, em_title);
            _ = em_t.fontSize(15).weight(.bold).color(p.text_primary).shrink0();
            _ = try empty_box.child(em_t);

            const em_hint = try gzig.text(arena, "Nhấn Enter để gửi tin nhắn, hoặc bấm '...' để đính kèm tệp, danh thiếp & ảnh");
            _ = em_hint.fontSize(12.5).color(p.text_muted).shrink0();
            _ = try empty_box.child(em_hint);
            _ = try main_pane.child(empty_box);
        }

        // Quick-Attach Strip (toggled by `...` button in composer)
        if (m.show_attach_menu) {
            const att = try gzig.div(arena);
            _ = att.row().wFull().px(14).py(8).gap(8).itemsCenter().bg(p.elevated_bg);
            att.style.border_widths = .{ .top = 1 };
            att.style.border_color = p.border;

            const att_items = [_]struct { id: []const u8, label: []const u8, cb: *const fn (?*anyopaque, *WindowContext) void }{
                .{ .id = "att-file", .label = "+ Thẻ tệp PDF", .cb = Handlers.onInsertFile },
                .{ .id = "att-card", .label = "+ Danh thiếp", .cb = Handlers.onInsertContact },
                .{ .id = "att-photo", .label = "+ Thẻ ảnh", .cb = Handlers.onInsertPhoto },
                .{ .id = "att-pin", .label = "+ Ghim tin cuối", .cb = Handlers.onPinLast },
            };
            for (att_items) |ai| {
                const chip = try gzig.div(arena);
                _ = chip.id(ElementId.fromSlice(ai.id))
                    .px(10)
                    .py(5)
                    .rounded(6)
                    .cursor(.hand)
                    .bg(p.input_bg)
                    .hoverBg(p.hover_bg)
                    .border(1, p.border)
                    .onClick(m, ai.cb);
                const cl = try gzig.text(arena, ai.label);
                _ = cl.fontSize(12).color(p.text_primary).shrink0();
                _ = try chip.child(cl);
                _ = try att.child(chip);
            }
            _ = try main_pane.child(att);
        }

        // Bottom Composer Bar (matches reference: `...` | borderless input | Smile + ThumbsUp/Send)
        const composer_bar = try gzig.div(arena);
        _ = composer_bar.row().wFull().px(12).py(8).gap(8).itemsCenter().bg(p.sidebar_bg);
        composer_bar.style.border_widths = .{ .top = 1 };
        composer_bar.style.border_color = p.border;

        _ = try composer_bar.child(try toolbarIcon(arena, ElementId.fromSlice("comp-dots"), m.icons.dots, 32, 16, m.show_attach_menu, p, m, Handlers.onToggleAttachMenu));

        const comp_input = try gzig.textInput(arena, ElementId.fromSlice("z-composer"), &m.composer_state, borderless_t);
        _ = comp_input.w(300).h(32).grow(1).fontSize(13.5).placeholder("Nhấn Enter để gửi, Shift + Enter để xuống dòng");
        comp_input.style.border_widths = .{};
        comp_input.style.padding = .{ .top = 4, .bottom = 4, .left = 4, .right = 4 };
        _ = try composer_bar.child(try comp_input.intoAny());

        _ = try composer_bar.child(try toolbarIcon(arena, ElementId.fromSlice("comp-smile"), m.icons.smile, 32, 18, false, p, m, Handlers.onToggleAttachMenu));

        const has_text = std.mem.trim(u8, m.composer_state.textSlice(), " \t\r\n").len > 0;
        const send_btn = try gzig.div(arena);
        _ = send_btn.id(ElementId.fromSlice("z-send"))
            .w(34)
            .h(34)
            .rounded(8)
            .justifyCenter()
            .itemsCenter()
            .cursor(.hand)
            .bg(if (has_text) p.primary else Rgba.transparent)
            .hoverBg(if (has_text) p.primary_hover else p.hover_bg)
            .focusable(m.send_btn_fh, "SendBtn")
            .onClick(m, Handlers.onSend);
        const sb_ic = try gzig.image(arena, if (has_text) m.icons.send else m.icons.thumb_up);
        _ = sb_ic.size(18).tint(if (has_text) Rgba.white else WARN_AMBER);
        _ = try send_btn.child(sb_ic);
        _ = try composer_bar.child(send_btn);

        _ = try main_pane.child(composer_bar);
    } else {
        const empty_wrap = try gzig.div(arena);
        _ = empty_wrap.col().wFull().grow(1).justifyCenter().itemsCenter().gap(8);
        const em_lbl = try gzig.text(arena, if (m.friends_loading) "Đang kết nối máy chủ Zalo..." else "Chọn một liên hệ để bắt đầu nhắn tin");
        _ = em_lbl.fontSize(14).color(p.text_muted).shrink0();
        _ = try empty_wrap.child(em_lbl);
        _ = try main_pane.child(empty_wrap);
    }
    _ = try root.child(main_pane);

    // =========================================================================
    // 4. OPTIONAL RIGHT INFO DRAWER (260px, toggled by header right-most icon)
    // =========================================================================
    if (m.show_info_panel and m.conversations.items.len > 0) {
        const conv = &m.conversations.items[m.active_conv_idx];
        const drawer = try gzig.div(arena);
        _ = drawer.col().w(260).hFull().p(16).gap(14).bg(p.sidebar_bg);
        drawer.style.border_widths = .{ .left = 1 };
        drawer.style.border_color = p.border;

        const d_hdr = try gzig.text(arena, "Thông tin hội thoại");
        _ = d_hdr.fontSize(14).weight(.bold).color(p.text_primary).shrink0();
        _ = try drawer.child(d_hdr);

        const prof = try gzig.div(arena);
        _ = prof.col().wFull().py(10).gap(8).itemsCenter();
        const pav = try gzig.div(arena);
        _ = pav.w(56).h(56).rounded(28).justifyCenter().itemsCenter().bg(Rgba.fromHex(conv.avatar_hex));
        const pi = try gzig.text(arena, conv.initials[0..]);
        _ = pi.fontSize(18).weight(.bold).color(Rgba.white).shrink0();
        _ = try pav.child(pi);
        _ = try prof.child(pav);
        const pname = try gzig.text(arena, conv.name);
        _ = pname.fontSize(14).weight(.bold).color(p.text_primary).shrink0();
        _ = try prof.child(pname);
        const psub = try gzig.text(arena, conv.subtitle);
        _ = psub.fontSize(12).color(p.text_muted).wrap(true);
        _ = try prof.child(psub);
        _ = try drawer.child(prof);

        const pin_hdr = try gzig.text(arena, "Tin nhắn đã ghim");
        _ = pin_hdr.fontSize(12).weight(.bold).color(p.text_muted).shrink0();
        _ = try drawer.child(pin_hdr);

        const pin_stat = try std.fmt.allocPrint(arena, "{d} ghi chú ghim · {d} tin nhắn", .{ conv.pins.items.len, conv.messages.items.len });
        const ps_t = try gzig.text(arena, pin_stat);
        _ = ps_t.fontSize(12).color(p.text_primary).shrink0();
        _ = try drawer.child(ps_t);

        const pg_btn = try gzig.button(arena, ElementId.fromSlice("drawer-pg"), "Cài đặt Privacy Guard");
        _ = pg_btn.theme(t).paddingXY(12, 6).fontSize(12).onClick(m, Handlers.onOpenSettings);
        _ = try drawer.child(try pg_btn.intoAny());

        _ = try root.child(drawer);
    }

    _ = try frame.child(root);

    if (tooltip_text) |tip| {
        const tip_wrap = try gzig.div(arena);
        _ = tip_wrap.absolute().left(62).top(tooltip_y).zIndex(250);
        const tp = try gzig.tooltip(arena, tip);
        _ = tp.theme(t);
        _ = try tip_wrap.child(try tp.intoAny());
        _ = try frame.child(tip_wrap);
    }

    try appendSettingsModal(frame, m, arena, t, p);
    try appendLogoutConfirmModal(frame, m, arena, t);
    return try frame.intoAny();
}

fn appendSettingsModal(root: *gzig.Div, m: *ZaloModel, arena: std.mem.Allocator, t: *const gzig.Theme, p: CtdoPalette) !void {
    const settings_modal = try gzig.modal(arena, ElementId.fromSlice("z-settings-modal"), m.show_settings_modal);
    _ = settings_modal.title("Privacy Guard & Tài khoản")
        .w(440)
        .theme(t)
        .onClose(m, Handlers.onCloseSettings);

    if (m.show_settings_modal) {
        const desc = try gzig.text(arena, "Ngăn gửi trạng thái hoạt động từ máy tính này lên máy chủ Zalo:");
        _ = desc.fontSize(12).color(p.text_muted).wrap(true);
        _ = try settings_modal.child(desc);

        const t1 = try gzig.toggle(arena, ElementId.fromSlice("pg-typing"), "Chặn trạng thái 'Đang nhập...' (typing)", m.privacy.block_typing);
        _ = t1.theme(t).fontSize(13).onChange(m, Handlers.onToggleTyping);
        _ = try settings_modal.child(try t1.intoAny());

        const t2 = try gzig.toggle(arena, ElementId.fromSlice("pg-delivered"), "Chặn báo 'Đã nhận' (delivered)", m.privacy.block_delivered);
        _ = t2.theme(t).fontSize(13).onChange(m, Handlers.onToggleDelivered);
        _ = try settings_modal.child(try t2.intoAny());

        const t3 = try gzig.toggle(arena, ElementId.fromSlice("pg-seen"), "Chặn báo 'Đã xem' (seen)", m.privacy.block_seen);
        _ = t3.theme(t).fontSize(13).onChange(m, Handlers.onToggleSeen);
        _ = try settings_modal.child(try t3.intoAny());

        if (m.session) |s| {
            const sess_box = try gzig.div(arena);
            _ = sess_box.col().wFull().p(10).gap(4).rounded(8).bg(p.input_bg).border(1, p.border);
            const s1 = try std.fmt.allocPrint(arena, "Tài khoản: {s}", .{s.display_name});
            const s1_txt = try gzig.text(arena, s1);
            _ = s1_txt.fontSize(12).weight(.bold).color(p.text_primary).shrink0();
            _ = try sess_box.child(s1_txt);
            const s2_txt = try gzig.text(arena, "Phiên đăng nhập đang hoạt động · Nhấn Esc để đóng");
            _ = s2_txt.fontSize(11).color(p.online).shrink0();
            _ = try sess_box.child(s2_txt);
            _ = try settings_modal.child(sess_box);
        }

        const foot = try gzig.div(arena);
        _ = foot.row().wFull().itemsCenter();
        const sp = try gzig.div(arena);
        _ = sp.grow(1);
        _ = try foot.child(sp);
        const close_b = try gzig.button(arena, ElementId.fromSlice("modal-close"), "Đóng");
        _ = close_b.theme(t).paddingXY(18, 7).onClick(m, Handlers.onCloseSettings);
        _ = try foot.child(try close_b.intoAny());
        _ = try settings_modal.child(foot);
    }
    _ = try root.child(try settings_modal.intoAny());
}

fn appendLogoutConfirmModal(root: *gzig.Div, m: *ZaloModel, arena: std.mem.Allocator, t: *const gzig.Theme) !void {
    const logout_modal = try gzig.modal(arena, ElementId.fromSlice("z-logout-modal"), m.show_logout_modal);
    _ = logout_modal.title("Đăng xuất khỏi Zalo?")
        .w(380)
        .theme(t)
        .onClose(m, Handlers.onCancelLogout);

    if (m.show_logout_modal) {
        const msg = try gzig.text(arena, "Phiên đăng nhập hiện tại trên máy tính này sẽ bị xóa. Bạn sẽ cần quét lại mã QR để đăng nhập.");
        _ = msg.fontSize(13).color(t.text_muted).wrap(true);
        _ = try logout_modal.child(msg);

        const foot = try gzig.div(arena);
        _ = foot.row().wFull().gap(8).itemsCenter();
        const sp = try gzig.div(arena);
        _ = sp.grow(1);
        _ = try foot.child(sp);

        const cancel_b = try gzig.button(arena, ElementId.fromSlice("logout-cancel"), "Hủy");
        _ = cancel_b.theme(t).paddingXY(16, 7).onClick(m, Handlers.onCancelLogout);
        _ = try foot.child(try cancel_b.intoAny());

        const ok_b = try gzig.div(arena);
        _ = ok_b.id(ElementId.fromSlice("logout-confirm"))
            .px(16)
            .py(7)
            .rounded(6)
            .cursor(.hand)
            .bg(BADGE_RED)
            .hoverBg(BADGE_RED_HOVER)
            .onClick(m, Handlers.onConfirmLogout);
        const ok_lbl = try gzig.text(arena, "Đăng xuất");
        _ = ok_lbl.fontSize(13).weight(.bold).color(Rgba.white).shrink0();
        _ = try ok_b.child(ok_lbl);
        _ = try foot.child(ok_b);

        _ = try logout_modal.child(foot);
    }
    _ = try root.child(try logout_modal.intoAny());
}
