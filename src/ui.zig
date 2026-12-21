//! Polished native Zalo PC desktop UI built with GZig + 48x48 SDF vector icons.
//! Implements all critique fixes (F1-F8):
//! - F1: Semantic error banner with inline Retry + helpful chat empty-state
//! - F2: Hover tooltips on every nav rail icon
//! - F3: Logout confirmation modal + visual separation from theme toggle
//! - F4: UTF-8 safe `...` truncation, unified search input, balanced 50/50 filter tabs
//! - F5: Keyboard shortcuts (Enter sends message, Esc closes modals, Tab focusable rail/send)
//! - F6: Developer telemetry (`GPU draws`, `ZPW_VER`) gated behind Wire Inspector toggle
//! - F7: Clean `CL` initials for Cloud của tôi
//! - F8: Single-edge 1px pane dividers (no 2px double seams) + right-aligned modal footers

const std = @import("std");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");
const model_mod = @import("model.zig");

const ZaloModel = model_mod.ZaloModel;
const ElementId = gzig.ElementId;
const WindowContext = gzig.WindowContext;
const AnyElement = gzig.AnyElement;
const Rgba = gzig.Rgba;

const ZALO_BLUE = Rgba.fromHex(0x0068FF);
const ZALO_BLUE_DARK = Rgba.fromHex(0x0055D4);
const DARK_PRIMARY = Rgba.fromHex(0x2563EB);
const DARK_PRIMARY_HOVER = Rgba.fromHex(0x60A5FA);
const ONLINE_GREEN = Rgba.fromHex(0x16A34A);
const BADGE_RED = Rgba.fromHex(0xDC2626);
const BADGE_RED_HOVER = Rgba.fromHex(0xB91C1C);
const WARN_AMBER = Rgba.fromHex(0xD97706);

/// Exact ctdozlite DESIGN.md palette ("Bàn làm việc ban đêm" One Dark + soft Light mode).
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
            .rail_bg = Rgba.fromHex(0x181B20),
            .sidebar_bg = Rgba.fromHex(0x22262B),
            .canvas_bg = Rgba.fromHex(0x1D2025),
            .elevated_bg = Rgba.fromHex(0x282D33),
            .hover_bg = Rgba.fromHex(0x2E333A),
            .selected_bg = Rgba.fromHex(0x1F344D),
            .input_bg = Rgba.fromHex(0x1A1D22),
            .border = Rgba.fromHex(0x373D45),
            .text_primary = Rgba.fromHex(0xE6E9EE),
            .text_muted = Rgba.fromHex(0x8E96A4),
            .primary = DARK_PRIMARY,
            .primary_hover = DARK_PRIMARY_HOVER,
            .online = Rgba.fromHex(0x4ADE80),
            .bubble_out_bg = Rgba.fromHex(0x1F344D),
            .bubble_out_text = Rgba.fromHex(0xEBF0F6),
            .bubble_out_meta = Rgba.fromHex(0x9DB2CC),
            .bubble_in_bg = Rgba.fromHex(0x282D33),
            .bubble_in_border = Rgba.fromHex(0x373D45),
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

const Handlers = struct {
    fn onToggleTheme(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.is_dark = !m.is_dark;
        wc.invalidate();
    }

    fn onToggleInspector(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.show_inspector = !m.show_inspector;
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

    fn onFilterAll(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.filter = .all;
        wc.invalidate();
    }

    fn onFilterOnline(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.filter = .online;
        wc.invalidate();
    }

    fn onSend(raw: ?*anyopaque, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        m.sendMessageAsync(m.composer_state.textSlice()) catch return;
        m.composer_state.setText("") catch {};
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

    /// Global keyboard shortcuts: Esc closes open modals; Enter in composer sends message.
    fn onGlobalKey(raw: ?*anyopaque, ev: *const gzig.PlatformEvent, wc: *WindowContext) void {
        const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
        if (ev.* != .key_down) return;
        const k = ev.key_down;
        if (k.repeat) return;

        if (k.key == .escape) {
            if (m.show_settings_modal or m.show_logout_modal) {
                m.show_settings_modal = false;
                m.show_logout_modal = false;
                wc.invalidate();
            }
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

/// UTF-8 safe truncation with `...` so text never clips mid-character in narrow sidebars.
fn truncateUtf8(arena: std.mem.Allocator, s: []const u8, max_chars: usize) ![]const u8 {
    var count: usize = 0;
    var byte_pos: usize = 0;
    while (byte_pos < s.len) {
        if (count >= max_chars) {
            return std.fmt.allocPrint(arena, "{s}...", .{s[0..byte_pos]});
        }
        const seq_len = std.unicode.utf8ByteSequenceLength(s[byte_pos]) catch 1;
        const next_pos = @min(byte_pos + seq_len, s.len);
        byte_pos = next_pos;
        count += 1;
    }
    return s;
}

/// Sleek 42x42 monochrome vector icon button with FocusHandle (F5) and hover tooltip tracking (F2).
fn iconButton(
    arena: std.mem.Allocator,
    elem_id: ElementId,
    img_data: gzig.ImageData,
    size_px: f32,
    icon_px: f32,
    active: bool,
    on_rail: bool,
    fh_opt: ?gzig.FocusHandle,
    t: *const gzig.Theme,
    ctx: ?*anyopaque,
    cb: *const fn (?*anyopaque, *WindowContext) void,
) !*gzig.Div {
    const btn = try gzig.div(arena);
    const bg_col = if (active)
        (if (on_rail) Rgba.white.withAlpha(0.22) else ZALO_BLUE.withAlpha(0.16))
    else
        Rgba.transparent;
    const hover_col = if (on_rail) Rgba.white.withAlpha(0.14) else t.surface_hover;
    const tint_col = if (on_rail)
        (if (active) Rgba.white else Rgba.white.withAlpha(0.78))
    else
        (if (active) ZALO_BLUE else t.text_muted);

    _ = btn.id(elem_id)
        .w(size_px)
        .h(size_px)
        .rounded(10)
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .bg(bg_col)
        .hoverBg(hover_col)
        .focusBorder(if (on_rail) Rgba.white else t.accent)
        .onClick(ctx, cb);
    if (fh_opt) |fh| {
        _ = btn.focusable(fh, "IconButton");
    }

    const ic = try gzig.image(arena, img_data);
    _ = ic.size(icon_px).tint(tint_col);
    _ = try btn.child(ic);
    return btn;
}

const TITLEBAR_H: f32 = 38.0;

/// Custom frameless titlebar replacing the default Windows black caption bar.
/// Supports OS-native drag-to-move, double-click maximize, and custom Minimize / Maximize / Close buttons.
fn renderCustomTitleBar(
    m: *ZaloModel,
    arena: std.mem.Allocator,
    p: CtdoPalette,
) !*gzig.Div {
    const bar = try gzig.div(arena);
    _ = bar.row()
        .wFull()
        .h(TITLEBAR_H)
        .itemsCenter()
        .justifyBetween()
        .bg(if (m.is_dark) Rgba.fromHex(0x181B20) else Rgba.fromHex(0xF1F5F9));
    bar.style.border_widths = .{ .bottom = 1 };
    bar.style.border_color = p.border;

    // Left + Center draggable caption region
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
    _ = title_lbl.fontSize(12).weight(.bold).color(p.text_primary).shrink0();
    _ = try drag_zone.child(title_lbl);

    const gzig_pill = try gzig.div(arena);
    _ = gzig_pill.px(6).py(2).rounded(4).bg(p.primary.withAlpha(0.16));
    const gzig_txt = try gzig.text(arena, "GZig");
    _ = gzig_txt.fontSize(10).weight(.bold).color(if (m.is_dark) DARK_PRIMARY_HOVER else ZALO_BLUE).shrink0();
    _ = try gzig_pill.child(gzig_txt);
    _ = try drag_zone.child(gzig_pill);

    const ctx_label: []const u8 = if (m.screen == .authenticated)
        (if (m.session) |s| s.display_name else "Zalo PC")
    else
        "Đăng nhập QR";
    const sep_dot = try gzig.text(arena, "·");
    _ = sep_dot.fontSize(12).color(p.text_muted.withAlpha(0.50)).shrink0();
    _ = try drag_zone.child(sep_dot);

    const ctx_txt = try gzig.text(arena, ctx_label);
    _ = ctx_txt.fontSize(12).color(p.text_muted.withAlpha(0.68)).shrink0();
    _ = try drag_zone.child(ctx_txt);

    _ = try bar.child(drag_zone);

    // Right window control buttons (Minimize / Maximize / Close with extra right breathing room)
    const controls = try gzig.div(arena);
    _ = controls.row().hFull().itemsCenter();

    const btn_min = try gzig.div(arena);
    _ = btn_min.id(ElementId.fromSlice("win-min"))
        .w(44)
        .hFull()
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .hoverBg(p.hover_bg)
        .onClick(m, Handlers.onWinMinimize);
    const ic_min = try gzig.image(arena, m.icons.win_min);
    _ = ic_min.size(13).tint(p.text_muted);
    _ = try btn_min.child(ic_min);
    _ = try controls.child(btn_min);

    const btn_max = try gzig.div(arena);
    _ = btn_max.id(ElementId.fromSlice("win-max"))
        .w(44)
        .hFull()
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .hoverBg(p.hover_bg)
        .onClick(m, Handlers.onWinMaximize);
    const ic_max = try gzig.image(arena, m.icons.win_max);
    _ = ic_max.size(12).tint(p.text_muted);
    _ = try btn_max.child(ic_max);
    _ = try controls.child(btn_max);

    const btn_close = try gzig.div(arena);
    _ = btn_close.id(ElementId.fromSlice("win-close"))
        .w(50)
        .hFull()
        .justifyCenter()
        .itemsCenter()
        .cursor(.hand)
        .hoverBg(Rgba.fromHex(0xE81123))
        .onClick(m, Handlers.onWinClose);
    const ic_close = try gzig.image(arena, m.icons.win_close);
    _ = ic_close.size(13).tint(p.text_primary);
    _ = try btn_close.child(ic_close);
    _ = try controls.child(btn_close);

    _ = try bar.child(controls);
    return bar;
}

pub fn renderApp(m: *ZaloModel, wc: *WindowContext) !AnyElement {
    // Register keyboard shortcuts on composer (Enter sends) and any currently focused element (Esc closes modals)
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
    const sz = wc.logicalSize();

    const p = CtdoPalette.forMode(m.is_dark);
    const root = try gzig.div(arena);
    _ = root.col()
        .w(sz.width)
        .h(sz.height)
        .bg(if (m.is_dark) p.canvas_bg else Rgba.fromHex(0xEEF4FF));

    _ = try root.child(try renderCustomTitleBar(m, arena, p));

    const top_bar = try gzig.div(arena);
    _ = top_bar.row().wFull().h(56).px(24).justifyBetween().itemsCenter();

    const brand_row = try gzig.div(arena);
    _ = brand_row.row().gap(10).itemsCenter();
    const badge = try gzig.div(arena);
    _ = badge.w(34).h(34).rounded(10).justifyCenter().itemsCenter().bg(ZALO_BLUE);
    const badge_ic = try gzig.image(arena, m.icons.chat);
    _ = badge_ic.size(19).tint(Rgba.white);
    _ = try badge.child(badge_ic);
    _ = try brand_row.child(badge);

    const app_lbl = try gzig.text(arena, "ctdozlite · GZig");
    _ = app_lbl.fontSize(16).weight(.bold).color(t.text).shrink0();
    _ = try brand_row.child(app_lbl);
    _ = try top_bar.child(brand_row);

    const top_right = try gzig.div(arena);
    _ = top_right.row().gap(8).itemsCenter();

    const guard_btn = try iconButton(
        arena,
        ElementId.fromSlice("qr-guard"),
        m.icons.shield,
        36,
        18,
        m.privacy.activeCount() > 0,
        false,
        m.rail_fhs[3],
        t,
        m,
        Handlers.onOpenSettings,
    );
    _ = try top_right.child(guard_btn);

    const theme_btn = try iconButton(
        arena,
        ElementId.fromSlice("qr-theme"),
        if (m.is_dark) m.icons.sun else m.icons.moon,
        36,
        18,
        false,
        false,
        m.rail_fhs[4],
        t,
        m,
        Handlers.onToggleTheme,
    );
    _ = try top_right.child(theme_btn);

    _ = try top_bar.child(top_right);
    _ = try root.child(top_bar);

    const center_wrap = try gzig.div(arena);
    _ = center_wrap.col().wFull().grow(1).justifyCenter().itemsCenter().p(20);

    const card = try gzig.div(arena);
    _ = card.col()
        .w(430)
        .p(28)
        .gap(16)
        .itemsCenter()
        .rounded(16)
        .bg(t.surface)
        .shadow(.{
            .color = Rgba.fromHexAlpha(0x0F172A_22),
            .offset = .{ .x = 0, .y = 12 },
            .blur_radius = 28,
        });

    const title = try gzig.text(arena, "Đăng nhập Zalo bằng mã QR");
    _ = title.fontSize(20).weight(.bold).color(t.text).shrink0();
    _ = try card.child(title);

    const subtitle = try gzig.text(arena, "Quét trực tiếp từ ứng dụng Zalo trên điện thoại");
    _ = subtitle.fontSize(13).color(t.text_muted).shrink0();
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
            .scanned, .syncing => ONLINE_GREEN,
            .failed => BADGE_RED,
            else => ZALO_BLUE.withAlpha(0.30),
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
        .scanned, .syncing => ONLINE_GREEN,
        .failed => BADGE_RED,
        .loading => WARN_AMBER,
        else => ZALO_BLUE,
    };
    const status_box = try gzig.div(arena);
    _ = status_box.wFull()
        .px(12)
        .py(8)
        .rounded(8)
        .justifyCenter()
        .itemsCenter()
        .bg(status_color.withAlpha(0.10))
        .border(1, status_color.withAlpha(0.28));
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
    _ = refresh_btn.theme(t)
        .active(true)
        .paddingXY(20, 8)
        .focusHandle(m.refresh_qr_fh)
        .onClick(m, Handlers.onRefreshQr);
    _ = try card.child(try refresh_btn.intoAny());

    _ = try center_wrap.child(card);
    _ = try root.child(center_wrap);

    try appendSettingsModal(root, m, arena, t);
    return try root.intoAny();
}

// =============================================================================
// 2. AUTHENTICATED REAL ZALO PC WORKSPACE
// =============================================================================

fn renderMessageRow(raw: ?*anyopaque, index: usize, arena: std.mem.Allocator) anyerror!AnyElement {
    const m: *ZaloModel = @ptrCast(@alignCast(raw.?));
    const t = m.currentTheme();
    const conv = &m.conversations.items[m.active_conv_idx];
    const msg = conv.messages.items[index];

    const row = try gzig.div(arena);
    _ = row.id(ElementId.fromSlice("z-msg").combine(index))
        .row()
        .wFull()
        .h(78)
        .px(18)
        .py(4)
        .itemsCenter();

    if (msg.from_me) {
        const spacer = try gzig.div(arena);
        _ = spacer.grow(1);
        _ = try row.child(spacer);
    }

    const bubble_bg = if (msg.from_me)
        (if (m.is_dark) Rgba.fromHex(0x1E40AF) else Rgba.fromHex(0xE5EFFF))
    else
        t.surface;
    const bubble_text = if (msg.from_me and m.is_dark) Rgba.white else t.text;
    const meta_color = if (msg.from_me and m.is_dark) Rgba.fromHex(0xBFDBFE) else t.text_muted;

    const bubble = try gzig.div(arena);
    _ = bubble.col()
        .maxW(520)
        .px(14)
        .py(8)
        .gap(3)
        .rounded(12)
        .overflowHidden()
        .bg(bubble_bg)
        .border(1, if (msg.from_me) ZALO_BLUE.withAlpha(0.42) else t.border);

    const header = try gzig.div(arena);
    _ = header.row().gap(8).itemsCenter();
    const sender_lbl = try gzig.text(arena, msg.sender);
    _ = sender_lbl.fontSize(11).weight(.bold).color(if (msg.from_me) meta_color else ZALO_BLUE).shrink0();
    _ = try header.child(sender_lbl);

    const time_lbl = try gzig.text(arena, msg.time);
    _ = time_lbl.fontSize(11).color(meta_color).shrink0();
    _ = try header.child(time_lbl);

    if (msg.from_me) {
        const st_str: []const u8 = switch (msg.status) {
            .sending => "Đang gửi...",
            .sent => "✓ Đã gửi",
            .failed => "! Lỗi gửi",
            .none => "",
        };
        if (st_str.len > 0) {
            const st_col = switch (msg.status) {
                .sending => WARN_AMBER,
                .sent => if (m.is_dark) Rgba.fromHex(0x86EFAC) else ONLINE_GREEN,
                .failed => BADGE_RED,
                .none => meta_color,
            };
            const st_lbl = try gzig.text(arena, st_str);
            _ = st_lbl.fontSize(10).weight(.bold).color(st_col).shrink0();
            _ = try header.child(st_lbl);
        }
    }
    _ = try bubble.child(header);

    const body_lbl = try gzig.text(arena, msg.body);
    _ = body_lbl.fontSize(13).color(bubble_text).wrap(true);
    _ = try bubble.child(body_lbl);

    _ = try row.child(bubble);
    return try row.intoAny();
}

fn renderChatWorkspace(m: *ZaloModel, wc: *WindowContext) !AnyElement {
    const arena = wc.arena();
    const t = m.currentTheme();
    const sz = wc.logicalSize();

    const p = CtdoPalette.forMode(m.is_dark);
    const frame = try gzig.div(arena);
    _ = frame.col().w(sz.width).h(sz.height).bg(p.canvas_bg);
    _ = try frame.child(try renderCustomTitleBar(m, arena, p));

    const root = try gzig.div(arena);
    _ = root.row().wFull().grow(1).bg(p.canvas_bg);

    // Track hovered rail icon for floating tooltip (F2)
    var tooltip_text: ?[]const u8 = null;
    var tooltip_y: f32 = 0;

    // 1. Sleek Left Nav Rail (60px) using ctdozlite DESIGN.md rail palette
    const rail = try gzig.div(arena);
    _ = rail.col()
        .w(60)
        .hFull()
        .py(14)
        .gap(8)
        .itemsCenter()
        .justifyBetween()
        .bg(p.rail_bg);
    if (m.is_dark) {
        rail.style.border_widths = .{ .right = 1 };
        rail.style.border_color = p.border;
    }

    const rail_top = try gzig.div(arena);
    _ = rail_top.col().gap(8).itemsCenter();

    const id_chat = ElementId.fromSlice("rail-chat");
    const id_ref = ElementId.fromSlice("rail-refresh");
    const id_term = ElementId.fromSlice("rail-term");
    const id_shield = ElementId.fromSlice("rail-shield");
    const id_theme = ElementId.fromSlice("rail-theme");
    const id_logout = ElementId.fromSlice("rail-logout");

    if (!m.show_settings_modal and !m.show_logout_modal and wc.mouse_pos.x >= 6 and wc.mouse_pos.x <= 54) {
        const my = wc.mouse_pos.y - TITLEBAR_H;
        if (my >= 14 and my <= 56) {
            tooltip_text = "Tin nhắn";
            tooltip_y = TITLEBAR_H + 22;
        } else if (my >= 64 and my <= 106) {
            tooltip_text = "Tải lại danh bạ";
            tooltip_y = TITLEBAR_H + 72;
        } else if (my >= 114 and my <= 156) {
            tooltip_text = "Kiểm tra giao thức (Dev)";
            tooltip_y = TITLEBAR_H + 122;
        } else if (my >= 164 and my <= 206) {
            tooltip_text = "Privacy Guard & Tài khoản";
            tooltip_y = TITLEBAR_H + 172;
        } else if (my >= sz.height - TITLEBAR_H - 120 and my <= sz.height - TITLEBAR_H - 74) {
            tooltip_text = if (m.is_dark) "Chuyển giao diện Sáng" else "Chuyển giao diện Tối";
            tooltip_y = @max(220, sz.height - 110);
        } else if (my >= sz.height - TITLEBAR_H - 58 and my <= sz.height - TITLEBAR_H - 12) {
            tooltip_text = "Đăng xuất";
            tooltip_y = @max(260, sz.height - 50);
        }
    }

    _ = try rail_top.child(try iconButton(
        arena,
        id_chat,
        m.icons.chat,
        42,
        21,
        !m.show_settings_modal and !m.show_inspector,
        true,
        m.rail_fhs[0],
        t,
        m,
        Handlers.onCloseSettings,
    ));
    _ = try rail_top.child(try iconButton(
        arena,
        id_ref,
        m.icons.refresh,
        42,
        19,
        m.friends_loading,
        true,
        m.rail_fhs[1],
        t,
        m,
        Handlers.onRefreshFriends,
    ));
    _ = try rail_top.child(try iconButton(
        arena,
        id_term,
        m.icons.terminal,
        42,
        19,
        m.show_inspector,
        true,
        m.rail_fhs[2],
        t,
        m,
        Handlers.onToggleInspector,
    ));
    _ = try rail_top.child(try iconButton(
        arena,
        id_shield,
        m.icons.shield,
        42,
        20,
        m.show_settings_modal,
        true,
        m.rail_fhs[3],
        t,
        m,
        Handlers.onOpenSettings,
    ));
    _ = try rail.child(rail_top);

    // Bottom rail: theme toggle separated by divider from destructive Logout (F3)
    const rail_bot = try gzig.div(arena);
    _ = rail_bot.col().gap(10).itemsCenter();
    _ = try rail_bot.child(try iconButton(
        arena,
        id_theme,
        if (m.is_dark) m.icons.sun else m.icons.moon,
        42,
        19,
        false,
        true,
        m.rail_fhs[4],
        t,
        m,
        Handlers.onToggleTheme,
    ));

    const sep = try gzig.div(arena);
    _ = sep.w(24).h(1).bg(Rgba.white.withAlpha(0.24));
    _ = try rail_bot.child(sep);

    _ = try rail_bot.child(try iconButton(
        arena,
        id_logout,
        m.icons.logout,
        42,
        19,
        m.show_logout_modal,
        true,
        m.rail_fhs[5],
        t,
        m,
        Handlers.onRequestLogout,
    ));
    _ = try rail.child(rail_bot);
    _ = try root.child(rail);

    // 2. Sidebar (310px, crisp single right border — ctdozlite DESIGN.md palette)
    const sidebar = try gzig.div(arena);
    _ = sidebar.col().w(310).hFull().bg(p.sidebar_bg);
    sidebar.style.border_widths = .{ .right = 1 };
    sidebar.style.border_color = p.border;

    // Arena-allocated borderless Theme for seamless single-frame Search & Composer inputs
    const borderless_t = try arena.create(gzig.Theme);
    borderless_t.* = t.*;
    borderless_t.bg = Rgba.transparent;
    borderless_t.surface = Rgba.transparent;
    borderless_t.border = Rgba.transparent;
    borderless_t.accent = Rgba.transparent;

    const sb_top = try gzig.div(arena);
    _ = sb_top.col().wFull().p(12).gap(10);

    // Sidebar title ("Tin nhắn" — avoids repeating user name already in titlebar) + neutral count badge
    const sb_title_row = try gzig.div(arena);
    _ = sb_title_row.row().wFull().justifyBetween().itemsCenter();
    const app_title = try gzig.text(arena, "Tin nhắn");
    _ = app_title.fontSize(15).weight(.bold).color(p.text_primary).shrink0();
    _ = try sb_title_row.child(app_title);

    const count_str = try std.fmt.allocPrint(arena, "{d} liên hệ", .{m.conversations.items.len});
    const count_pill = try gzig.div(arena);
    _ = count_pill.px(8).py(3).rounded(10).bg(p.elevated_bg);
    const count_txt = try gzig.text(arena, if (m.friends_loading) "Đang tải..." else count_str);
    _ = count_txt.fontSize(11).weight(.bold).color(if (m.friends_loading) WARN_AMBER else p.text_muted).shrink0();
    _ = try count_pill.child(count_txt);
    _ = try sb_title_row.child(count_pill);
    _ = try sb_top.child(sb_title_row);

    // Single-frame borderless search container (zero nested borders!)
    const search_wrap = try gzig.div(arena);
    _ = search_wrap.row()
        .wFull()
        .px(10)
        .py(2)
        .gap(6)
        .itemsCenter()
        .rounded(8)
        .bg(p.input_bg)
        .border(1, p.border.withAlpha(0.55));
    const search_ic = try gzig.icon(arena, .search);
    _ = search_ic.size(14).tint(p.text_muted);
    _ = try search_wrap.child(search_ic);
    const search_box = try gzig.textInput(arena, ElementId.fromSlice("z-search"), &m.search_state, borderless_t);
    _ = search_box.w(236).h(30).grow(1).fontSize(13).placeholder("Tìm bạn bè Zalo...");
    search_box.style.border_widths = .{};
    search_box.style.padding = .{ .top = 4, .bottom = 4, .left = 2, .right = 4 };
    _ = try search_wrap.child(try search_box.intoAny());
    _ = try sb_top.child(search_wrap);

    // Subtle, non-glaring 50/50 segmented filter control
    const seg_bar = try gzig.div(arena);
    _ = seg_bar.row()
        .wFull()
        .p(3)
        .gap(4)
        .rounded(8)
        .bg(p.input_bg);

    const active_tab_bg = if (m.is_dark) Rgba.fromHex(0x313844) else Rgba.white;
    const active_tab_txt = p.text_primary;

    const tab_all_active = m.filter == .all;
    const tab_all = try gzig.div(arena);
    _ = tab_all.id(ElementId.fromSlice("seg-all"))
        .row()
        .grow(1)
        .py(6)
        .justifyCenter()
        .itemsCenter()
        .rounded(6)
        .cursor(.hand)
        .bg(if (tab_all_active) active_tab_bg else Rgba.transparent)
        .hoverBg(if (tab_all_active) active_tab_bg else p.hover_bg)
        .onClick(m, Handlers.onFilterAll);
    const tab_all_lbl = try gzig.text(arena, "Tất cả");
    _ = tab_all_lbl.fontSize(12).weight(if (tab_all_active) .bold else .regular).color(if (tab_all_active) active_tab_txt else p.text_muted).shrink0();
    _ = try tab_all.child(tab_all_lbl);
    _ = try seg_bar.child(tab_all);

    const tab_on_active = m.filter == .online;
    const tab_on = try gzig.div(arena);
    _ = tab_on.id(ElementId.fromSlice("seg-online"))
        .row()
        .grow(1)
        .py(6)
        .justifyCenter()
        .itemsCenter()
        .rounded(6)
        .cursor(.hand)
        .bg(if (tab_on_active) active_tab_bg else Rgba.transparent)
        .hoverBg(if (tab_on_active) active_tab_bg else p.hover_bg)
        .onClick(m, Handlers.onFilterOnline);
    const tab_on_lbl = try gzig.text(arena, "Đang online");
    _ = tab_on_lbl.fontSize(12).weight(if (tab_on_active) .bold else .regular).color(if (tab_on_active) active_tab_txt else p.text_muted).shrink0();
    _ = try tab_on.child(tab_on_lbl);
    _ = try seg_bar.child(tab_on);

    _ = try sb_top.child(seg_bar);

    // Semantic warning/error banner directly in sidebar with Retry button (F1)
    if (m.friends_error.len > 0) {
        const err_box = try gzig.div(arena);
        _ = err_box.col()
            .wFull()
            .p(10)
            .gap(8)
            .rounded(8)
            .bg(WARN_AMBER.withAlpha(0.12))
            .border(1, WARN_AMBER.withAlpha(0.45));
        const err_lbl = try gzig.text(arena, m.friends_error);
        _ = err_lbl.fontSize(12).color(if (m.is_dark) Rgba.fromHex(0xFDE68A) else Rgba.fromHex(0x92400E)).wrap(true);
        _ = try err_box.child(err_lbl);

        const retry_btn = try gzig.button(arena, ElementId.fromSlice("sb-retry"), "Thử tải lại");
        _ = retry_btn.theme(t).paddingXY(10, 4).fontSize(11).onClick(m, Handlers.onRefreshFriends);
        _ = try err_box.child(try retry_btn.intoAny());
        _ = try sb_top.child(err_box);
    }

    _ = try sidebar.child(sb_top);

    // Conversation list (F4: clean tinted selection, no one-sided bar, UTF-8 `...` truncation)
    const conv_sv = try gzig.scrollView(arena, ElementId.fromSlice("z-conv-sv"));
    _ = conv_sv.theme(t).wFull().grow(1).gap(4).state(&m.conv_scroll);

    for (m.conversations.items, 0..) |*conv, idx| {
        if (!m.matchesFilter(conv)) continue;
        const is_active = idx == m.active_conv_idx;
        const cctx = try arena.create(ConvClickCtx);
        cctx.* = .{ .model = m, .idx = idx };

        // Flat-by-default conversation row: transparent at rest, subtle fill on hover/selected, ZERO borders!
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

        const av = try gzig.div(arena);
        _ = av.w(40).h(40).rounded(20).justifyCenter().itemsCenter().bg(Rgba.fromHex(conv.avatar_hex));
        const av_txt = try gzig.text(arena, conv.initials[0..]);
        _ = av_txt.fontSize(12).weight(.bold).color(Rgba.white).shrink0();
        _ = try av.child(av_txt);
        _ = try item.child(av);

        const info = try gzig.div(arena);
        _ = info.col().grow(1).gap(2).overflowHidden();
        const name_trunc = try truncateUtf8(arena, conv.name, 22);
        const name_txt = try gzig.text(arena, name_trunc);
        _ = name_txt.fontSize(13).weight(if (is_active) .bold else .regular).color(p.text_primary).shrink0();
        _ = try info.child(name_txt);

        const prev_trunc = try truncateUtf8(arena, conv.lastPreview(), 25);
        const prev_txt = try gzig.text(arena, prev_trunc);
        _ = prev_txt.fontSize(12).color(p.text_muted).shrink0();
        _ = try info.child(prev_txt);
        _ = try item.child(info);

        if (conv.online and !conv.is_cloud) {
            const on_dot = try gzig.div(arena);
            _ = on_dot.w(8).h(8).rounded(4).bg(p.online);
            _ = try item.child(on_dot);
        }
        _ = try conv_sv.child(item);
    }

    _ = try sidebar.child(try conv_sv.intoAny());
    _ = try root.child(sidebar);

    // 3. Main Chat Workspace (One Dark #1D2025 / Light #EBF0F7 canvas)
    const main_pane = try gzig.div(arena);
    _ = main_pane.col().grow(1).hFull().bg(p.canvas_bg);

    if (m.conversations.items.len > 0) {
        const conv = &m.conversations.items[m.active_conv_idx];

        // Header with single bottom border + semantic subtitle color (green ONLY when actually Online)
        const chat_hdr = try gzig.div(arena);
        _ = chat_hdr.row()
            .wFull()
            .h(60)
            .px(18)
            .justifyBetween()
            .itemsCenter()
            .bg(p.sidebar_bg);
        chat_hdr.style.border_widths = .{ .bottom = 1 };
        chat_hdr.style.border_color = p.border;

        const hdr_left = try gzig.div(arena);
        _ = hdr_left.row().gap(10).itemsCenter();
        const hdr_av = try gzig.div(arena);
        _ = hdr_av.w(38).h(38).rounded(19).justifyCenter().itemsCenter().bg(Rgba.fromHex(conv.avatar_hex));
        const hdr_av_txt = try gzig.text(arena, conv.initials[0..]);
        _ = hdr_av_txt.fontSize(12).weight(.bold).color(Rgba.white).shrink0();
        _ = try hdr_av.child(hdr_av_txt);
        _ = try hdr_left.child(hdr_av);

        const hdr_meta = try gzig.div(arena);
        _ = hdr_meta.col().gap(2);
        const hdr_name = try gzig.text(arena, conv.name);
        _ = hdr_name.fontSize(15).weight(.bold).color(p.text_primary).shrink0();
        _ = try hdr_meta.child(hdr_name);

        const is_live_online = conv.online and !conv.is_cloud and std.mem.eql(u8, conv.subtitle, "Đang hoạt động");
        const hdr_sub = try gzig.text(arena, conv.subtitle);
        _ = hdr_sub.fontSize(12).color(if (is_live_online) p.online else p.text_muted).shrink0();
        _ = try hdr_meta.child(hdr_sub);
        _ = try hdr_left.child(hdr_meta);
        _ = try chat_hdr.child(hdr_left);

        // Developer GPU pill ONLY shown when Wire Inspector (`>_`) is active (F6)
        if (m.show_inspector) {
            const gpu_pill = try gzig.div(arena);
            _ = gpu_pill.px(10).py(5).rounded(6).bg(t.bg).border(1, t.border);
            const gpu_str = try std.fmt.allocPrint(arena, "GPU: {d} draws · SDF", .{wc.last_stats.draw_calls});
            const gpu_txt = try gzig.text(arena, gpu_str);
            _ = gpu_txt.fontSize(11).color(t.info_color).shrink0();
            _ = try gpu_pill.child(gpu_txt);
            _ = try chat_hdr.child(gpu_pill);
        }
        _ = try main_pane.child(chat_hdr);

        // Optional Developer Wire Inspector Strip
        if (m.show_inspector) {
            const insp = try gzig.div(arena);
            _ = insp.col()
                .wFull()
                .px(18)
                .py(8)
                .gap(3)
                .bg(if (m.is_dark) Rgba.fromHex(0x0D1524) else Rgba.fromHex(0xEFF6FF));
            insp.style.border_widths = .{ .bottom = 1 };
            insp.style.border_color = ZALO_BLUE.withAlpha(0.30);

            const l1 = if (m.last_frame_len > 0)
                try std.fmt.allocPrint(
                    arena,
                    "ZALO API [POST /api/message/sms | {d}B | {d}us]  HEX: {s}",
                    .{ m.last_frame_len, m.last_worker_us, m.last_frame_hex },
                )
            else
                "ZALO API: Sẵn sàng gửi gói tin mã hóa AES-CBC";
            const l1_txt = try gzig.text(arena, l1);
            _ = l1_txt.fontSize(11).weight(.bold).color(t.info_color).shrink0();
            _ = try insp.child(l1_txt);

            if (m.status_banner.len > 0) {
                const l2_color = if (m.friends_error.len > 0) WARN_AMBER else ONLINE_GREEN;
                const l2_txt = try gzig.text(arena, m.status_banner);
                _ = l2_txt.fontSize(11).color(l2_color).shrink0();
                _ = try insp.child(l2_txt);
            }
            _ = try main_pane.child(insp);
        }

        // Message list OR helpful empty-state (F1)
        if (conv.messages.items.len > 0) {
            const msg_list = try gzig.uniformList(
                arena,
                ElementId.fromSlice("z-msg-list"),
                conv.messages.items.len,
                78.0,
                m,
                renderMessageRow,
            );
            _ = msg_list.theme(t).wFull().grow(1).state(&m.msg_scroll);
            _ = try main_pane.child(try msg_list.intoAny());
        } else {
            const empty_box = try gzig.div(arena);
            _ = empty_box.col().wFull().grow(1).justifyCenter().itemsCenter().gap(10).p(24);
            const em_icon_wrap = try gzig.div(arena);
            _ = em_icon_wrap.w(56).h(56).rounded(28).justifyCenter().itemsCenter().bg(ZALO_BLUE.withAlpha(0.10));
            const em_ic = try gzig.image(arena, m.icons.chat);
            _ = em_ic.size(28).tint(ZALO_BLUE);
            _ = try em_icon_wrap.child(em_ic);
            _ = try empty_box.child(em_icon_wrap);

            const em_title = try std.fmt.allocPrint(arena, "Bắt đầu trò chuyện với {s}", .{conv.name});
            const em_t_lbl = try gzig.text(arena, em_title);
            _ = em_t_lbl.fontSize(15).weight(.bold).color(t.text).shrink0();
            _ = try empty_box.child(em_t_lbl);

            const em_hint = try gzig.text(arena, "Gõ tin nhắn ở ô bên dưới và nhấn Enter để gửi ngay qua Zalo");
            _ = em_hint.fontSize(13).color(t.text_muted).shrink0();
            _ = try empty_box.child(em_hint);
            _ = try main_pane.child(empty_box);
        }

        // Unified single-pill composer: borderless TextInput + integrated Send button
        const composer_bar = try gzig.div(arena);
        _ = composer_bar.row().wFull().px(16).py(10).itemsCenter().bg(p.sidebar_bg);
        composer_bar.style.border_widths = .{ .top = 1 };
        composer_bar.style.border_color = p.border;

        const composer_pill = try gzig.div(arena);
        _ = composer_pill.row()
            .wFull()
            .px(10)
            .py(5)
            .gap(8)
            .itemsCenter()
            .rounded(12)
            .bg(p.input_bg)
            .border(1, p.border.withAlpha(0.70));

        const comp_input = try gzig.textInput(arena, ElementId.fromSlice("z-composer"), &m.composer_state, borderless_t);
        _ = comp_input.w(300).h(32).grow(1).fontSize(13.5).placeholder("Nhập tin nhắn... (nhấn Enter để gửi)");
        comp_input.style.border_widths = .{};
        comp_input.style.padding = .{ .top = 4, .bottom = 4, .left = 4, .right = 4 };
        _ = try composer_pill.child(try comp_input.intoAny());

        const send_box = try gzig.div(arena);
        _ = send_box.id(ElementId.fromSlice("z-send"))
            .row()
            .px(14)
            .py(7)
            .gap(6)
            .rounded(8)
            .itemsCenter()
            .cursor(.hand)
            .bg(p.primary)
            .hoverBg(p.primary_hover)
            .focusable(m.send_btn_fh, "SendButton")
            .focusBorder(Rgba.white)
            .onClick(m, Handlers.onSend);
        const send_ic = try gzig.image(arena, m.icons.send);
        _ = send_ic.size(15).tint(Rgba.white);
        _ = try send_box.child(send_ic);
        const send_lbl = try gzig.text(arena, "Gửi");
        _ = send_lbl.fontSize(13).weight(.bold).color(Rgba.white).shrink0();
        _ = try send_box.child(send_lbl);
        _ = try composer_pill.child(send_box);

        _ = try composer_bar.child(composer_pill);
        _ = try main_pane.child(composer_bar);
    } else {
        const empty_wrap = try gzig.div(arena);
        _ = empty_wrap.col().wFull().grow(1).justifyCenter().itemsCenter().gap(8);
        const em_lbl = try gzig.text(arena, if (m.friends_loading) "Đang tải danh bạ Zalo..." else "Chọn một liên hệ để bắt đầu nhắn tin");
        _ = em_lbl.fontSize(14).color(t.text_muted).shrink0();
        _ = try empty_wrap.child(em_lbl);
        _ = try main_pane.child(empty_wrap);
    }

    _ = try root.child(main_pane);
    _ = try frame.child(root);

    // Floating hover tooltip for Left Nav Rail (F2)
    if (tooltip_text) |tip| {
        const tip_wrap = try gzig.div(arena);
        _ = tip_wrap.absolute().left(66).top(tooltip_y).zIndex(250);
        const tp = try gzig.tooltip(arena, tip);
        _ = tp.theme(t);
        _ = try tip_wrap.child(try tp.intoAny());
        _ = try frame.child(tip_wrap);
    }

    try appendSettingsModal(frame, m, arena, t);
    try appendLogoutConfirmModal(frame, m, arena, t);
    return try frame.intoAny();
}

fn appendSettingsModal(root: *gzig.Div, m: *ZaloModel, arena: std.mem.Allocator, t: *const gzig.Theme) !void {
    const settings_modal = try gzig.modal(arena, ElementId.fromSlice("z-settings-modal"), m.show_settings_modal);
    _ = settings_modal.title("Privacy Guard & Tài khoản")
        .w(440)
        .theme(t)
        .onClose(m, Handlers.onCloseSettings);

    if (m.show_settings_modal) {
        const desc = try gzig.text(arena, "Ngăn gửi trạng thái hoạt động từ máy tính này lên máy chủ Zalo:");
        _ = desc.fontSize(12).color(t.text_muted).wrap(true);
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
            _ = sess_box.col().wFull().p(10).gap(4).rounded(8).bg(t.bg).border(1, t.border);
            const s1 = try std.fmt.allocPrint(arena, "Tài khoản: {s}", .{s.display_name});
            const s1_txt = try gzig.text(arena, s1);
            _ = s1_txt.fontSize(12).weight(.bold).color(t.text).shrink0();
            _ = try sess_box.child(s1_txt);

            if (m.show_inspector) {
                const s2 = try std.fmt.allocPrint(arena, "UID: {s} · ZPW_VER={s} · {s}", .{ s.uid, protocol.ZPW_VER, s.friend_host });
                const s2_txt = try gzig.text(arena, s2);
                _ = s2_txt.fontSize(11).color(t.text_muted).wrap(true);
                _ = try sess_box.child(s2_txt);
            } else {
                const s2_txt = try gzig.text(arena, "Phiên đăng nhập đang hoạt động · Nhấn Esc để đóng");
                _ = s2_txt.fontSize(11).color(ONLINE_GREEN).shrink0();
                _ = try sess_box.child(s2_txt);
            }
            _ = try settings_modal.child(sess_box);
        }

        // Right-aligned modal footer (F8)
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

/// Logout confirmation modal (F3 — prevents accidental 1-click session deletion).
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
