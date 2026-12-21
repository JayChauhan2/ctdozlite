//! Pure-Zig procedural anti-aliased SDF vector icon generator (32x32 RGBA).
//! Covers the full Zalo PC desktop icon set: nav rail, header toolbar, composer,
//! file/contact/photo cards, and frameless window controls.

const std = @import("std");
const gzig = @import("gzig");

pub const IconSet = struct {
    // Nav rail & core
    user: gzig.ImageData,
    chat: gzig.ImageData,
    folder: gzig.ImageData,
    contacts: gzig.ImageData,
    qr: gzig.ImageData,
    shield: gzig.ImageData,
    terminal: gzig.ImageData,
    sun: gzig.ImageData,
    moon: gzig.ImageData,
    briefcase: gzig.ImageData,
    logout: gzig.ImageData,
    refresh: gzig.ImageData,

    // Sidebar & Header toolbar
    search: gzig.ImageData,
    bell: gzig.ImageData,
    plus: gzig.ImageData,
    tag: gzig.ImageData,
    filter: gzig.ImageData,
    add_user: gzig.ImageData,
    board: gzig.ImageData,
    phone: gzig.ImageData,
    video: gzig.ImageData,
    panel_right: gzig.ImageData,

    // Message cards & Composer
    download: gzig.ImageData,
    copy: gzig.ImageData,
    photo: gzig.ImageData,
    dots: gzig.ImageData,
    smile: gzig.ImageData,
    thumb_up: gzig.ImageData,
    send: gzig.ImageData,

    // Window controls
    win_min: gzig.ImageData,
    win_max: gzig.ImageData,
    win_close: gzig.ImageData,

    pub fn init(alloc: std.mem.Allocator) !IconSet {
        return .{
            .user = try renderIcon(alloc, 0x1C0001, sdfUser),
            .chat = try renderIcon(alloc, 0x1C0002, sdfChat),
            .folder = try renderIcon(alloc, 0x1C0003, sdfFolder),
            .contacts = try renderIcon(alloc, 0x1C0004, sdfContacts),
            .qr = try renderIcon(alloc, 0x1C0005, sdfQr),
            .shield = try renderIcon(alloc, 0x1C0006, sdfShield),
            .terminal = try renderIcon(alloc, 0x1C0007, sdfTerminal),
            .sun = try renderIcon(alloc, 0x1C0008, sdfSun),
            .moon = try renderIcon(alloc, 0x1C0009, sdfMoon),
            .briefcase = try renderIcon(alloc, 0x1C000A, sdfBriefcase),
            .logout = try renderIcon(alloc, 0x1C000B, sdfLogout),
            .refresh = try renderIcon(alloc, 0x1C000C, sdfRefresh),

            .search = try renderIcon(alloc, 0x1C0010, sdfSearch),
            .bell = try renderIcon(alloc, 0x1C0011, sdfBell),
            .plus = try renderIcon(alloc, 0x1C0012, sdfPlus),
            .tag = try renderIcon(alloc, 0x1C0013, sdfTag),
            .filter = try renderIcon(alloc, 0x1C0014, sdfFilter),
            .add_user = try renderIcon(alloc, 0x1C0015, sdfAddUser),
            .board = try renderIcon(alloc, 0x1C0016, sdfBoard),
            .phone = try renderIcon(alloc, 0x1C0017, sdfPhone),
            .video = try renderIcon(alloc, 0x1C0018, sdfVideo),
            .panel_right = try renderIcon(alloc, 0x1C0019, sdfPanelRight),

            .download = try renderIcon(alloc, 0x1C0020, sdfDownload),
            .copy = try renderIcon(alloc, 0x1C0021, sdfCopy),
            .photo = try renderIcon(alloc, 0x1C0022, sdfPhoto),
            .dots = try renderIcon(alloc, 0x1C0023, sdfDots),
            .smile = try renderIcon(alloc, 0x1C0024, sdfSmile),
            .thumb_up = try renderIcon(alloc, 0x1C0025, sdfThumbUp),
            .send = try renderIcon(alloc, 0x1C0026, sdfSend),

            .win_min = try renderIcon(alloc, 0x1C0030, sdfWinMin),
            .win_max = try renderIcon(alloc, 0x1C0031, sdfWinMax),
            .win_close = try renderIcon(alloc, 0x1C0032, sdfWinClose),
        };
    }

    pub fn deinit(self: *IconSet, alloc: std.mem.Allocator) void {
        inline for (@typeInfo(IconSet).@"struct".fields) |f| {
            @field(self, f.name).deinit(alloc);
        }
    }
};

const ICON_SIZE: u16 = 32;
const SdfFn = *const fn (x: f32, y: f32) f32;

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

fn sdfUser(x: f32, y: f32) f32 {
    const head = sdCircle(x, y, 0.0, -0.28, 0.24);
    const body = @max(sdCircle(x, y, 0.0, 0.62, 0.50), y - 0.56);
    return @min(head, body);
}

fn sdfChat(x: f32, y: f32) f32 {
    const body = stroke(sdRoundedBox(x, y, 0.0, -0.06, 0.66, 0.50, 0.22), 0.075);
    const tail = @min(
        sdSegment(x, y, -0.40, 0.42, -0.56, 0.70, 0.075),
        sdSegment(x, y, -0.56, 0.70, -0.14, 0.44, 0.075),
    );
    const l1 = sdSegment(x, y, -0.32, -0.16, 0.32, -0.16, 0.06);
    const l2 = sdSegment(x, y, -0.32, 0.08, 0.14, 0.08, 0.06);
    return @min(@min(body, tail), @min(l1, l2));
}

fn sdfFolder(x: f32, y: f32) f32 {
    const base = stroke(sdRoundedBox(x, y, 0.0, 0.10, 0.68, 0.46, 0.14), 0.075);
    const tab = sdSegment(x, y, -0.56, -0.36, -0.10, -0.36, 0.075);
    const tab_d = sdSegment(x, y, -0.10, -0.36, 0.04, -0.22, 0.075);
    return @min(base, @min(tab, tab_d));
}

fn sdfContacts(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.56, 0.64, 0.12), 0.07);
    const head = sdCircle(x, y, 0.0, -0.18, 0.16);
    const body = @max(sdCircle(x, y, 0.0, 0.38, 0.32), y - 0.34);
    return @min(frame, @min(head, body));
}

fn sdfQr(x: f32, y: f32) f32 {
    // Corner scan brackets + center plus
    const tl = @min(sdSegment(x, y, -0.62, -0.62, -0.24, -0.62, 0.07), sdSegment(x, y, -0.62, -0.62, -0.62, -0.24, 0.07));
    const tr = @min(sdSegment(x, y, 0.62, -0.62, 0.24, -0.62, 0.07), sdSegment(x, y, 0.62, -0.62, 0.62, -0.24, 0.07));
    const bl = @min(sdSegment(x, y, -0.62, 0.62, -0.24, 0.62, 0.07), sdSegment(x, y, -0.62, 0.62, -0.62, 0.24, 0.07));
    const br = @min(sdSegment(x, y, 0.62, 0.62, 0.24, 0.62, 0.07), sdSegment(x, y, 0.62, 0.62, 0.62, 0.24, 0.07));
    const c = @min(sdSegment(x, y, -0.22, 0.0, 0.22, 0.0, 0.065), sdSegment(x, y, 0.0, -0.22, 0.0, 0.22, 0.065));
    return @min(@min(@min(tl, tr), @min(bl, br)), c);
}

fn sdfShield(x: f32, y: f32) f32 {
    const top_l = sdSegment(x, y, 0.0, -0.72, -0.58, -0.46, 0.07);
    const top_r = sdSegment(x, y, 0.0, -0.72, 0.58, -0.46, 0.07);
    const side_l = sdSegment(x, y, -0.58, -0.46, -0.52, 0.14, 0.07);
    const side_r = sdSegment(x, y, 0.58, -0.46, 0.52, 0.14, 0.07);
    const bot_l = sdSegment(x, y, -0.52, 0.14, 0.0, 0.72, 0.07);
    const bot_r = sdSegment(x, y, 0.52, 0.14, 0.0, 0.72, 0.07);
    const chk1 = sdSegment(x, y, -0.22, 0.02, -0.04, 0.20, 0.065);
    const chk2 = sdSegment(x, y, -0.04, 0.20, 0.28, -0.16, 0.065);
    return @min(@min(@min(top_l, top_r), @min(@min(side_l, side_r), @min(bot_l, bot_r))), @min(chk1, chk2));
}

fn sdfTerminal(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.70, 0.56, 0.16), 0.07);
    const c1 = sdSegment(x, y, -0.36, -0.18, -0.12, 0.0, 0.065);
    const c2 = sdSegment(x, y, -0.36, 0.18, -0.12, 0.0, 0.065);
    const under = sdSegment(x, y, 0.04, 0.18, 0.36, 0.18, 0.065);
    return @min(frame, @min(@min(c1, c2), under));
}

fn sdfSun(x: f32, y: f32) f32 {
    var d = stroke(sdCircle(x, y, 0.0, 0.0, 0.32), 0.075);
    const rays = [_][4]f32{
        .{ 0.0, -0.54, 0.0, -0.74 },   .{ 0.0, 0.54, 0.0, 0.74 },
        .{ -0.54, 0.0, -0.74, 0.0 },   .{ 0.54, 0.0, 0.74, 0.0 },
        .{ -0.38, -0.38, -0.52, -0.52 }, .{ 0.38, -0.38, 0.52, -0.52 },
        .{ -0.38, 0.38, -0.52, 0.52 },   .{ 0.38, 0.38, 0.52, 0.52 },
    };
    for (rays) |r| d = @min(d, sdSegment(x, y, r[0], r[1], r[2], r[3], 0.065));
    return d;
}

fn sdfMoon(x: f32, y: f32) f32 {
    const outer = sdCircle(x, y, 0.06, 0.0, 0.62);
    const cut = sdCircle(x, y, 0.36, -0.22, 0.50);
    return @max(outer, -cut);
}

fn sdfBriefcase(x: f32, y: f32) f32 {
    const box = stroke(sdRoundedBox(x, y, 0.0, 0.10, 0.66, 0.44, 0.12), 0.07);
    const handle = stroke(sdRoundedBox(x, y, 0.0, -0.44, 0.24, 0.14, 0.06), 0.07);
    const mid = sdSegment(x, y, -0.62, 0.04, 0.62, 0.04, 0.06);
    return @min(box, @min(handle, mid));
}

fn sdfLogout(x: f32, y: f32) f32 {
    const top = sdSegment(x, y, -0.58, -0.58, 0.04, -0.58, 0.075);
    const left = sdSegment(x, y, -0.58, -0.58, -0.58, 0.58, 0.075);
    const bot = sdSegment(x, y, -0.58, 0.58, 0.04, 0.58, 0.075);
    const shaft = sdSegment(x, y, -0.10, 0.0, 0.62, 0.0, 0.075);
    const head1 = sdSegment(x, y, 0.36, -0.26, 0.62, 0.0, 0.075);
    const head2 = sdSegment(x, y, 0.36, 0.26, 0.62, 0.0, 0.075);
    return @min(@min(top, @min(left, bot)), @min(shaft, @min(head1, head2)));
}

fn sdfRefresh(x: f32, y: f32) f32 {
    const ring = stroke(sdCircle(x, y, 0.0, 0.0, 0.54), 0.075);
    const gap_mask = sdRoundedBox(x, y, 0.42, -0.42, 0.24, 0.24, 0.0);
    const arc = @max(ring, -gap_mask);
    const a1 = sdSegment(x, y, 0.26, -0.58, 0.52, -0.32, 0.07);
    const a2 = sdSegment(x, y, 0.52, -0.32, 0.20, -0.24, 0.07);
    return @min(arc, @min(a1, a2));
}

fn sdfSearch(x: f32, y: f32) f32 {
    const ring = stroke(sdCircle(x, y, -0.14, -0.14, 0.44), 0.075);
    const handle = sdSegment(x, y, 0.18, 0.18, 0.64, 0.64, 0.08);
    return @min(ring, handle);
}

fn sdfBell(x: f32, y: f32) f32 {
    const dome = stroke(sdRoundedBox(x, y, 0.0, -0.06, 0.44, 0.46, 0.34), 0.075);
    const brim = sdSegment(x, y, -0.58, 0.40, 0.58, 0.40, 0.075);
    const clapper = sdCircle(x, y, 0.0, 0.62, 0.10);
    return @min(@min(dome, brim), clapper);
}

fn sdfPlus(x: f32, y: f32) f32 {
    return @min(sdSegment(x, y, -0.54, 0.0, 0.54, 0.0, 0.075), sdSegment(x, y, 0.0, -0.54, 0.0, 0.54, 0.075));
}

fn sdfTag(x: f32, y: f32) f32 {
    const e1 = sdSegment(x, y, -0.54, -0.54, 0.04, -0.54, 0.07);
    const e2 = sdSegment(x, y, -0.54, -0.54, -0.54, 0.04, 0.07);
    const e3 = sdSegment(x, y, 0.04, -0.54, 0.60, 0.02, 0.07);
    const e4 = sdSegment(x, y, -0.54, 0.04, 0.02, 0.60, 0.07);
    const e5 = sdSegment(x, y, 0.60, 0.02, 0.02, 0.60, 0.07);
    const hole = sdCircle(x, y, -0.26, -0.26, 0.08);
    return @min(@min(@min(e1, e2), @min(e3, @min(e4, e5))), hole);
}

fn sdfFilter(x: f32, y: f32) f32 {
    const l1 = sdSegment(x, y, -0.60, -0.36, 0.60, -0.36, 0.07);
    const l2 = sdSegment(x, y, -0.38, 0.0, 0.38, 0.0, 0.07);
    const l3 = sdSegment(x, y, -0.18, 0.36, 0.18, 0.36, 0.07);
    return @min(l1, @min(l2, l3));
}

fn sdfAddUser(x: f32, y: f32) f32 {
    const head = stroke(sdCircle(x, y, -0.18, -0.32, 0.22), 0.07);
    const body = @max(stroke(sdCircle(x, y, -0.18, 0.58, 0.48), 0.07), y - 0.52);
    const p1 = sdSegment(x, y, 0.34, 0.0, 0.72, 0.0, 0.065);
    const p2 = sdSegment(x, y, 0.53, -0.19, 0.53, 0.19, 0.065);
    return @min(@min(head, body), @min(p1, p2));
}

fn sdfBoard(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.64, 0.52, 0.12), 0.07);
    const l1 = sdSegment(x, y, -0.36, -0.18, 0.36, -0.18, 0.06);
    const l2 = sdSegment(x, y, -0.36, 0.10, 0.16, 0.10, 0.06);
    return @min(frame, @min(l1, l2));
}

fn sdfPhone(x: f32, y: f32) f32 {
    const s1 = sdSegment(x, y, -0.44, -0.48, -0.22, -0.26, 0.11);
    const s2 = sdSegment(x, y, 0.26, 0.22, 0.48, 0.44, 0.11);
    const arc = @max(stroke(sdCircle(x, y, 0.28, -0.28, 0.72), 0.09), @max(x - 0.42, -y - 0.42));
    return @min(@min(s1, s2), arc);
}

fn sdfVideo(x: f32, y: f32) f32 {
    const cam = stroke(sdRoundedBox(x, y, -0.18, 0.0, 0.46, 0.38, 0.12), 0.07);
    const l1 = sdSegment(x, y, 0.30, -0.14, 0.66, -0.32, 0.07);
    const l2 = sdSegment(x, y, 0.30, 0.14, 0.66, 0.32, 0.07);
    const l3 = sdSegment(x, y, 0.66, -0.32, 0.66, 0.32, 0.07);
    return @min(cam, @min(l1, @min(l2, l3)));
}

fn sdfPanelRight(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.64, 0.54, 0.12), 0.07);
    const div = sdSegment(x, y, 0.18, -0.52, 0.18, 0.52, 0.07);
    return @min(frame, div);
}

fn sdfDownload(x: f32, y: f32) f32 {
    const shaft = sdSegment(x, y, 0.0, -0.56, 0.0, 0.26, 0.075);
    const l = sdSegment(x, y, -0.28, -0.02, 0.0, 0.26, 0.075);
    const r = sdSegment(x, y, 0.28, -0.02, 0.0, 0.26, 0.075);
    const tray = sdSegment(x, y, -0.54, 0.56, 0.54, 0.56, 0.075);
    return @min(@min(shaft, @min(l, r)), tray);
}

fn sdfCopy(x: f32, y: f32) f32 {
    const front = stroke(sdRoundedBox(x, y, 0.14, 0.14, 0.40, 0.46, 0.10), 0.07);
    const back_t = sdSegment(x, y, -0.48, -0.54, 0.16, -0.54, 0.07);
    const back_l = sdSegment(x, y, -0.48, -0.54, -0.48, 0.16, 0.07);
    return @min(front, @min(back_t, back_l));
}

fn sdfPhoto(x: f32, y: f32) f32 {
    const frame = stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.64, 0.52, 0.12), 0.07);
    const sun_d = sdCircle(x, y, -0.26, -0.18, 0.11);
    const m1 = sdSegment(x, y, -0.44, 0.34, -0.08, -0.02, 0.07);
    const m2 = sdSegment(x, y, -0.08, -0.02, 0.14, 0.18, 0.07);
    const m3 = sdSegment(x, y, 0.14, 0.18, 0.34, 0.02, 0.07);
    const m4 = sdSegment(x, y, 0.34, 0.02, 0.52, 0.34, 0.07);
    return @min(@min(frame, sun_d), @min(@min(m1, m2), @min(m3, m4)));
}

fn sdfDots(x: f32, y: f32) f32 {
    return @min(sdCircle(x, y, -0.42, 0.0, 0.11), @min(sdCircle(x, y, 0.0, 0.0, 0.11), sdCircle(x, y, 0.42, 0.0, 0.11)));
}

fn sdfSmile(x: f32, y: f32) f32 {
    const ring = stroke(sdCircle(x, y, 0.0, 0.0, 0.62), 0.07);
    const e1 = sdCircle(x, y, -0.22, -0.16, 0.08);
    const e2 = sdCircle(x, y, 0.22, -0.16, 0.08);
    const mouth = @max(stroke(sdCircle(x, y, 0.0, 0.06, 0.30), 0.065), -y + 0.12);
    return @min(@min(ring, @min(e1, e2)), mouth);
}

fn sdfThumbUp(x: f32, y: f32) f32 {
    const palm = stroke(sdRoundedBox(x, y, 0.16, 0.14, 0.38, 0.36, 0.14), 0.075);
    const cuff = stroke(sdRoundedBox(x, y, -0.46, 0.18, 0.16, 0.32, 0.06), 0.075);
    const thumb = sdSegment(x, y, -0.08, -0.20, 0.08, -0.58, 0.09);
    return @min(@min(palm, cuff), thumb);
}

fn sdfSend(x: f32, y: f32) f32 {
    const e1 = sdSegment(x, y, -0.62, -0.48, 0.66, 0.0, 0.075);
    const e2 = sdSegment(x, y, 0.66, 0.0, -0.62, 0.48, 0.075);
    const e3 = sdSegment(x, y, -0.62, -0.48, -0.36, 0.0, 0.075);
    const e4 = sdSegment(x, y, -0.62, 0.48, -0.36, 0.0, 0.075);
    const mid = sdSegment(x, y, -0.36, 0.0, 0.16, 0.0, 0.06);
    return @min(@min(e1, e2), @min(@min(e3, e4), mid));
}

fn sdfWinMin(x: f32, y: f32) f32 {
    return sdSegment(x, y, -0.46, 0.0, 0.46, 0.0, 0.065);
}

fn sdfWinMax(x: f32, y: f32) f32 {
    return stroke(sdRoundedBox(x, y, 0.0, 0.0, 0.44, 0.44, 0.08), 0.065);
}

fn sdfWinClose(x: f32, y: f32) f32 {
    return @min(sdSegment(x, y, -0.42, -0.42, 0.42, 0.42, 0.068), sdSegment(x, y, 0.42, -0.42, -0.42, 0.42, 0.068));
}

test "IconSet generates all 32 32x32 RGBA vector icons cleanly without leaks" {
    var icons = try IconSet.init(std.testing.allocator);
    defer icons.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u16, 32), icons.chat.width);
    try std.testing.expectEqual(@as(u16, 32), icons.panel_right.height);
    try std.testing.expectEqual(@as(usize, 32 * 32 * 4), icons.thumb_up.pixels.len);
}
