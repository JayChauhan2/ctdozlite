//! Pure-Zig procedural anti-aliased SDF vector icon generator (48x48 RGBA).
//! Rendered into white+alpha `gzig.ImageData` so `.tint(color)` produces crisp
//! monochrome icons on any DPI and in both Light and Dark themes — zero emojis, zero ugly text boxes.

const std = @import("std");
const gzig = @import("gzig");

pub const IconSet = struct {
    chat: gzig.ImageData,
    contacts: gzig.ImageData,
    shield: gzig.ImageData,
    terminal: gzig.ImageData,
    qr: gzig.ImageData,
    sun: gzig.ImageData,
    moon: gzig.ImageData,
    send: gzig.ImageData,
    refresh: gzig.ImageData,
    logout: gzig.ImageData,
    win_min: gzig.ImageData,
    win_max: gzig.ImageData,
    win_close: gzig.ImageData,

    pub fn init(alloc: std.mem.Allocator) !IconSet {
        var chat = try renderIcon(alloc, 0x1C0001, sdfChat);
        errdefer chat.deinit(alloc);
        var contacts = try renderIcon(alloc, 0x1C0002, sdfContacts);
        errdefer contacts.deinit(alloc);
        var shield = try renderIcon(alloc, 0x1C0003, sdfShield);
        errdefer shield.deinit(alloc);
        var terminal = try renderIcon(alloc, 0x1C0004, sdfTerminal);
        errdefer terminal.deinit(alloc);
        var qr = try renderIcon(alloc, 0x1C0005, sdfQr);
        errdefer qr.deinit(alloc);
        var sun = try renderIcon(alloc, 0x1C0006, sdfSun);
        errdefer sun.deinit(alloc);
        var moon = try renderIcon(alloc, 0x1C0007, sdfMoon);
        errdefer moon.deinit(alloc);
        var send = try renderIcon(alloc, 0x1C0008, sdfSend);
        errdefer send.deinit(alloc);
        var refresh = try renderIcon(alloc, 0x1C0009, sdfRefresh);
        errdefer refresh.deinit(alloc);
        var logout = try renderIcon(alloc, 0x1C000A, sdfLogout);
        errdefer logout.deinit(alloc);
        var win_min = try renderIcon(alloc, 0x1C000B, sdfWinMin);
        errdefer win_min.deinit(alloc);
        var win_max = try renderIcon(alloc, 0x1C000C, sdfWinMax);
        errdefer win_max.deinit(alloc);
        var win_close = try renderIcon(alloc, 0x1C000D, sdfWinClose);
        errdefer win_close.deinit(alloc);

        return .{
            .chat = chat,
            .contacts = contacts,
            .shield = shield,
            .terminal = terminal,
            .qr = qr,
            .sun = sun,
            .moon = moon,
            .send = send,
            .refresh = refresh,
            .logout = logout,
            .win_min = win_min,
            .win_max = win_max,
            .win_close = win_close,
        };
    }

    pub fn deinit(self: *IconSet, alloc: std.mem.Allocator) void {
        self.chat.deinit(alloc);
        self.contacts.deinit(alloc);
        self.shield.deinit(alloc);
        self.terminal.deinit(alloc);
        self.qr.deinit(alloc);
        self.sun.deinit(alloc);
        self.moon.deinit(alloc);
        self.send.deinit(alloc);
        self.refresh.deinit(alloc);
        self.logout.deinit(alloc);
        self.win_min.deinit(alloc);
        self.win_max.deinit(alloc);
        self.win_close.deinit(alloc);
    }
};

const ICON_SIZE: u16 = 48;
const SdfFn = *const fn (x: f32, y: f32) f32; // Normalized [-1, 1], negative = inside

fn renderIcon(alloc: std.mem.Allocator, icon_id: u64, sdf: SdfFn) !gzig.ImageData {
    const pixels = try alloc.alloc(u8, @as(usize, ICON_SIZE) * @as(usize, ICON_SIZE) * 4);
    const inv = 2.0 / @as(f32, @floatFromInt(ICON_SIZE));
    const aa = inv * 0.9;

    for (0..ICON_SIZE) |py| {
        const y = (@as(f32, @floatFromInt(py)) + 0.5) * inv - 1.0;
        for (0..ICON_SIZE) |px| {
            const x = (@as(f32, @floatFromInt(px)) + 0.5) * inv - 1.0;
            const d = sdf(x, y);
            const cov = std.math.clamp(0.5 - d / aa, 0.0, 1.0);
            const a: u8 = @intFromFloat(@round(cov * 255.0));
            const off = (py * ICON_SIZE + px) * 4;
            // Premultiplied white + alpha
            pixels[off + 0] = a;
            pixels[off + 1] = a;
            pixels[off + 2] = a;
            pixels[off + 3] = a;
        }
    }
    return .{
        .id = icon_id,
        .width = ICON_SIZE,
        .height = ICON_SIZE,
        .pixels = pixels,
        .format = .rgba8_premul,
        .owned = true,
    };
}

// =============================================================================
// 2D SDF PRIMITIVES
// =============================================================================

fn sdCircle(x: f32, y: f32, cx: f32, cy: f32, r: f32) f32 {
    return @sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy)) - r;
}

fn sdRoundedBox(x: f32, y: f32, cx: f32, cy: f32, bx: f32, by: f32, r: f32) f32 {
    const qx = @abs(x - cx) - bx + r;
    const qy = @abs(y - cy) - by + r;
    const ox = @max(qx, 0.0);
    const oy = @max(qy, 0.0);
    return @sqrt(ox * ox + oy * oy) + @min(@max(qx, qy), 0.0) - r;
}

fn sdSegment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32, r: f32) f32 {
    const pax = px - ax;
    const pay = py - ay;
    const bax = bx - ax;
    const bay = by - ay;
    const denom = bax * bax + bay * bay;
    const h = if (denom > 1e-6) std.math.clamp((pax * bax + pay * bay) / denom, 0.0, 1.0) else 0.0;
    const dx = pax - bax * h;
    const dy = pay - bay * h;
    return @sqrt(dx * dx + dy * dy) - r;
}

fn stroke(d: f32, half_w: f32) f32 {
    return @abs(d) - half_w;
}

// =============================================================================
// ICON DEFINITIONS
// =============================================================================

/// Speech bubble with 3 subtle message dots
fn sdfChat(x: f32, y: f32) f32 {
    const body = stroke(sdRoundedBox(x, y, 0.0, -0.06, 0.68, 0.52, 0.24), 0.075);
    const tail = @min(
        sdSegment(x, y, -0.42, 0.44, -0.58, 0.72, 0.075),
        sdSegment(x, y, -0.58, 0.72, -0.14, 0.46, 0.075),
    );
    const dot1 = sdCircle(x, y, -0.26, -0.06, 0.075);
    const dot2 = sdCircle(x, y, 0.0, -0.06, 0.075);
    const dot3 = sdCircle(x, y, 0.26, -0.06, 0.075);
    return @min(@min(body, tail), @min(dot1, @min(dot2, dot3)));
}

/// User contacts icon (head + shoulders arc)
fn sdfContacts(x: f32, y: f32) f32 {
    const head = stroke(sdCircle(x, y, 0.0, -0.34, 0.26), 0.075);
    const shoulders_full = stroke(sdCircle(x, y, 0.0, 0.72, 0.58), 0.075);
    const shoulders = @max(shoulders_full, y - 0.64);
    return @min(head, shoulders);
}

/// Security Shield + inner checkmark (Privacy Guard)
fn sdfShield(x: f32, y: f32) f32 {
    const top_l = sdSegment(x, y, 0.0, -0.72, -0.58, -0.46, 0.07);
    const top_r = sdSegment(x, y, 0.0, -0.72, 0.58, -0.46, 0.07);
    const side_l = sdSegment(x, y, -0.58, -0.46, -0.52, 0.14, 0.07);
    const side_r = sdSegment(x, y, 0.58, -0.46, 0.52, 0.14, 0.07);
    const bot_l = sdSegment(x, y, -0.52, 0.14, 0.0, 0.72, 0.07);
    const bot_r = sdSegment(x, y, 0.52, 0.14, 0.0, 0.72, 0.07);
    const chk1 = sdSegment(x, y, -0.22, 0.02, -0.04, 0.20, 0.065);
    const chk2 = sdSegment(x, y, -0.04, 0.20, 0.28, -0.16, 0.065);
    const outline = @min(@min(top_l, top_r), @min(@min(side_l, side_r), @min(bot_l, bot_r)));
    return @min(outline, @min(chk1, chk2));
}

/// Terminal / Wire inspector (`>_` inside rounded frame)
fn sdfTerminal(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.70, 0.56, 0.16), 0.07);
    const c1 = sdSegment(x, y, -0.36, -0.18, -0.12, 0.0, 0.065);
    const c2 = sdSegment(x, y, -0.36, 0.18, -0.12, 0.0, 0.065);
    const under = sdSegment(x, y, 0.04, 0.18, 0.36, 0.18, 0.065);
    return @min(frame, @min(@min(c1, c2), under));
}

/// Crisp QR 3-finder-square icon
fn sdfQr(x: f32, y: f32) f32 {
    const tl = stroke(sdRoundedBox(x, y, -0.36, -0.36, 0.26, 0.26, 0.06), 0.065);
    const tr = stroke(sdRoundedBox(x, y, 0.36, -0.36, 0.26, 0.26, 0.06), 0.065);
    const bl = stroke(sdRoundedBox(x, y, -0.36, 0.36, 0.26, 0.26, 0.06), 0.065);
    const d1 = sdRoundedBox(x, y, 0.22, 0.22, 0.10, 0.10, 0.02);
    const d2 = sdRoundedBox(x, y, 0.48, 0.48, 0.10, 0.10, 0.02);
    const d3 = sdRoundedBox(x, y, 0.48, 0.20, 0.09, 0.09, 0.02);
    return @min(@min(tl, @min(tr, bl)), @min(d1, @min(d2, d3)));
}

/// Clean monochrome Sun (ring + 8 crisp rays)
fn sdfSun(x: f32, y: f32) f32 {
    var d = stroke(sdCircle(x, y, 0.0, 0.0, 0.32), 0.075);
    const rays = [_][4]f32{
        .{ 0.0, -0.54, 0.0, -0.74 },
        .{ 0.0, 0.54, 0.0, 0.74 },
        .{ -0.54, 0.0, -0.74, 0.0 },
        .{ 0.54, 0.0, 0.74, 0.0 },
        .{ -0.38, -0.38, -0.52, -0.52 },
        .{ 0.38, -0.38, 0.52, -0.52 },
        .{ -0.38, 0.38, -0.52, 0.52 },
        .{ 0.38, 0.38, 0.52, 0.52 },
    };
    for (rays) |r| {
        d = @min(d, sdSegment(x, y, r[0], r[1], r[2], r[3], 0.065));
    }
    return d;
}

/// Clean monochrome Crescent Moon
fn sdfMoon(x: f32, y: f32) f32 {
    const outer = sdCircle(x, y, 0.06, 0.0, 0.62);
    const cut = sdCircle(x, y, 0.36, -0.22, 0.50);
    return @max(outer, -cut);
}

/// Paper-plane Send icon
fn sdfSend(x: f32, y: f32) f32 {
    const e1 = sdSegment(x, y, -0.62, -0.48, 0.66, 0.0, 0.075);
    const e2 = sdSegment(x, y, 0.66, 0.0, -0.62, 0.48, 0.075);
    const e3 = sdSegment(x, y, -0.62, -0.48, -0.36, 0.0, 0.075);
    const e4 = sdSegment(x, y, -0.62, 0.48, -0.36, 0.0, 0.075);
    const mid = sdSegment(x, y, -0.36, 0.0, 0.16, 0.0, 0.06);
    return @min(@min(e1, e2), @min(@min(e3, e4), mid));
}

/// Circular Refresh arrow
fn sdfRefresh(x: f32, y: f32) f32 {
    const ring = stroke(sdCircle(x, y, 0.0, 0.0, 0.54), 0.075);
    // Open a clean gap in top-right quadrant
    const gap_mask = sdRoundedBox(x, y, 0.42, -0.42, 0.24, 0.24, 0.0);
    const arc = @max(ring, -gap_mask);
    const a1 = sdSegment(x, y, 0.26, -0.58, 0.52, -0.32, 0.07);
    const a2 = sdSegment(x, y, 0.52, -0.32, 0.20, -0.24, 0.07);
    return @min(arc, @min(a1, a2));
}

/// Logout door + right arrow
fn sdfLogout(x: f32, y: f32) f32 {
    const top = sdSegment(x, y, -0.58, -0.58, 0.04, -0.58, 0.075);
    const left = sdSegment(x, y, -0.58, -0.58, -0.58, 0.58, 0.075);
    const bot = sdSegment(x, y, -0.58, 0.58, 0.04, 0.58, 0.075);
    const shaft = sdSegment(x, y, -0.10, 0.0, 0.62, 0.0, 0.075);
    const head1 = sdSegment(x, y, 0.36, -0.26, 0.62, 0.0, 0.075);
    const head2 = sdSegment(x, y, 0.36, 0.26, 0.62, 0.0, 0.075);
    return @min(@min(top, @min(left, bot)), @min(shaft, @min(head1, head2)));
}

/// Crisp window minimize line (`—`)
fn sdfWinMin(x: f32, y: f32) f32 {
    return sdSegment(x, y, -0.46, 0.0, 0.46, 0.0, 0.065);
}

/// Crisp window maximize rounded square (`□`)
fn sdfWinMax(x: f32, y: f32) f32 {
    return stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.44, 0.44, 0.08), 0.065);
}

/// Crisp window close cross (`×`)
fn sdfWinClose(x: f32, y: f32) f32 {
    const d1 = sdSegment(x, y, -0.42, -0.42, 0.42, 0.42, 0.068);
    const d2 = sdSegment(x, y, 0.42, -0.42, -0.42, 0.42, 0.068);
    return @min(d1, d2);
}

test "IconSet generates all 48x48 RGBA vector icons cleanly without leaks" {
    var icons = try IconSet.init(std.testing.allocator);
    defer icons.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 48), icons.chat.width);
    try std.testing.expectEqual(@as(u32, 48), icons.shield.height);
    try std.testing.expectEqual(@as(usize, 48 * 48 * 4), icons.send.pixels.len);
}
