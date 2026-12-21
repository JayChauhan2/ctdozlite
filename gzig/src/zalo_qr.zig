//! Real Zalo PC QR login over HTTPS/TLS using pure Zig 0.16.0 `std.http.Client`.
//! Zero external crates — ports `ctdozlite/src/qr.rs` & `login.rs` directly to Zig.

const std = @import("std");
const gzig = @import("gzig");
const protocol = @import("protocol.zig");

const AUTH_HOSTS = [_][]const u8{
    "https://wpa.zaloapp.com",
    "https://wpa.chat.zalo.me",
};

const USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ZaloPC/26.11.12 Chrome/128.0.0.0 Electron/32.0.0 Safari/537.36";

pub const HttpResponse = struct {
    status: u16,
    body: []u8,
    zpw_sek: ?[]u8 = null,

    pub fn deinit(self: *HttpResponse, alloc: std.mem.Allocator) void {
        alloc.free(self.body);
        if (self.zpw_sek) |s| alloc.free(s);
    }
};

pub const QrTicket = struct {
    token_id: []u8,
    chk_wait_scan: []u8,
    chk_wait_cfirm: []u8,
    qr_timeout: u64,
    qr_image: gzig.ImageData,

    pub fn deinit(self: *QrTicket, alloc: std.mem.Allocator) void {
        alloc.free(self.token_id);
        alloc.free(self.chk_wait_scan);
        alloc.free(self.chk_wait_cfirm);
        self.qr_image.deinit(alloc);
    }
};

pub const ScanPollResult = union(enum) {
    waiting,
    scanned: []u8, // display_name (owned)
    failed: []u8, // error message (owned)

    pub fn deinit(self: *ScanPollResult, alloc: std.mem.Allocator) void {
        switch (self.*) {
            .waiting => {},
            .scanned => |s| alloc.free(s),
            .failed => |s| alloc.free(s),
        }
    }
};

pub const ConfirmPollResult = union(enum) {
    waiting,
    confirmed: struct {
        zpw_sek: []u8,
        display_name: []u8,
    },
    failed: []u8,

    pub fn deinit(self: *ConfirmPollResult, alloc: std.mem.Allocator) void {
        switch (self.*) {
            .waiting => {},
            .confirmed => |c| {
                alloc.free(c.zpw_sek);
                alloc.free(c.display_name);
            },
            .failed => |s| alloc.free(s),
        }
    }
};

/// RFC-3986 percent-encoding for URL query values.
pub fn urlEncode(alloc: std.mem.Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    const hex = "0123456789ABCDEF";
    for (input) |c| {
        const unreserved = std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '~';
        if (unreserved) {
            try out.append(alloc, c);
        } else {
            try out.appendSlice(alloc, &.{ '%', hex[c >> 4], hex[c & 0x0F] });
        }
    }
    return out.toOwnedSlice(alloc);
}

/// Perform an HTTPS GET with Zalo PC headers, reading body + extracting `zpw_sek` cookie.
pub fn httpGet(
    alloc: std.mem.Allocator,
    io: std.Io,
    url: []const u8,
    cookie_header: ?[]const u8,
) !HttpResponse {
    var client: std.http.Client = .{
        .allocator = alloc,
        .io = io,
    };
    defer client.deinit();

    const uri = try std.Uri.parse(url);
    var extra_buf: [4]std.http.Header = undefined;
    var extra_len: usize = 0;
    extra_buf[extra_len] = .{ .name = "Origin", .value = "https://chat.zalo.me" };
    extra_len += 1;
    extra_buf[extra_len] = .{ .name = "Referer", .value = "https://chat.zalo.me/" };
    extra_len += 1;
    extra_buf[extra_len] = .{ .name = "Accept", .value = "application/json, text/plain, */*" };
    extra_len += 1;
    if (cookie_header) |ck| {
        extra_buf[extra_len] = .{ .name = "Cookie", .value = ck };
        extra_len += 1;
    }

    var req = try client.request(.GET, uri, .{
        .headers = .{
            .user_agent = .{ .override = USER_AGENT },
        },
        .extra_headers = extra_buf[0..extra_len],
        .keep_alive = false,
    });
    defer req.deinit();

    try req.sendBodiless();

    var redirect_buf: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(&redirect_buf);

    // Extract `zpw_sek=...` from any Set-Cookie response header.
    var zpw_sek: ?[]u8 = null;
    errdefer if (zpw_sek) |s| alloc.free(s);
    var it = response.head.iterateHeaders();
    while (it.next()) |hdr| {
        if (std.ascii.eqlIgnoreCase(hdr.name, "set-cookie")) {
            if (extractCookieValue(hdr.value, "zpw_sek")) |val| {
                if (val.len > 0 and !std.mem.eql(u8, val, "EXPIRED")) {
                    if (zpw_sek) |old| alloc.free(old);
                    zpw_sek = try alloc.dupe(u8, val);
                }
            }
        }
    }

    const decompress_buf: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => try alloc.alloc(u8, std.compress.zstd.default_window_len),
        .deflate, .gzip => try alloc.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer if (decompress_buf.len > 0) alloc.free(decompress_buf);

    var transfer_buf: [4096]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer_buf, &decompress, decompress_buf);
    const body = try reader.allocRemaining(alloc, .limited(2 * 1024 * 1024));
    errdefer alloc.free(body);

    return .{
        .status = @intFromEnum(response.head.status),
        .body = body,
        .zpw_sek = zpw_sek,
    };
}

fn extractCookieValue(header_val: []const u8, name: []const u8) ?[]const u8 {
    const semi = std.mem.indexOfScalar(u8, header_val, ';') orelse header_val.len;
    const pair = std.mem.trim(u8, header_val[0..semi], " \t");
    const eq = std.mem.indexOfScalar(u8, pair, '=') orelse return null;
    const k = std.mem.trim(u8, pair[0..eq], " \t");
    if (!std.mem.eql(u8, k, name)) return null;
    return std.mem.trim(u8, pair[eq + 1 ..], " \t");
}

/// Generate a realistic Zalo PC IMEI string (deterministic-safe fallback).
pub fn generateImei(alloc: std.mem.Allocator) ![]u8 {
    var rnd_bytes: [16]u8 = undefined;
    const io = std.Io.Threaded.global_single_threaded.io();
    io.random(&rnd_bytes);
    const hex = try protocol.encodeHexUpper(alloc, &rnd_bytes);
    defer alloc.free(hex);
    return std.fmt.allocPrint(alloc, "{s}-{s}-{s}-{s}-{s}-gzig", .{
        hex[0..8],
        hex[8..12],
        hex[12..16],
        hex[16..20],
        hex[20..32],
    });
}

fn unixNowMs(io: std.Io) i64 {
    const ts = std.Io.Clock.real.now(io);
    return @intCast(@divTrunc(ts.nanoseconds, std.time.ns_per_ms));
}

/// Request a REAL QR ticket + 22KB server-rendered PNG (`self_g=0`) from Zalo's login server.
pub fn requestQr(
    alloc: std.mem.Allocator,
    io: std.Io,
    imei: []const u8,
    computer_name: []const u8,
) !QrTicket {
    const client_time_str = try std.fmt.allocPrint(alloc, "{d}", .{unixNowMs(io)});
    defer alloc.free(client_time_str);

    const sign_params = [_]protocol.SignParam{
        .{ .key = "client_time", .val = client_time_str },
        .{ .key = "client_version", .val = protocol.ZPW_VER },
        .{ .key = "computer_name", .val = computer_name },
        .{ .key = "imei", .val = imei },
        .{ .key = "language", .val = "vi" },
        .{ .key = "logged_uids", .val = "[]" },
        .{ .key = "qr_form", .val = "0" },
        .{ .key = "self_g", .val = "0" }, // Ask Zalo server to render the official PNG!
        .{ .key = "type", .val = protocol.ZPW_TYPE },
    };
    const sig = try protocol.signKey(alloc, "reqqr", &sign_params);

    // Build sorted query string with signkey
    var q_buf: std.ArrayList(u8) = .empty;
    defer q_buf.deinit(alloc);
    const all_params = [_]protocol.SignParam{
        .{ .key = "client_time", .val = client_time_str },
        .{ .key = "client_version", .val = protocol.ZPW_VER },
        .{ .key = "computer_name", .val = computer_name },
        .{ .key = "imei", .val = imei },
        .{ .key = "language", .val = "vi" },
        .{ .key = "logged_uids", .val = "[]" },
        .{ .key = "qr_form", .val = "0" },
        .{ .key = "self_g", .val = "0" },
        .{ .key = "signkey", .val = &sig },
        .{ .key = "type", .val = protocol.ZPW_TYPE },
    };
    for (all_params, 0..) |p, idx| {
        if (idx > 0) try q_buf.append(alloc, '&');
        try q_buf.appendSlice(alloc, p.key);
        try q_buf.append(alloc, '=');
        const enc = try urlEncode(alloc, p.val);
        defer alloc.free(enc);
        try q_buf.appendSlice(alloc, enc);
    }

    var last_err: anyerror = error.NoAuthHostAvailable;
    for (AUTH_HOSTS) |host| {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/login/reqqr?{s}", .{ host, q_buf.items });
        defer alloc.free(url);

        var resp = httpGet(alloc, io, url, null) catch |err| {
            last_err = err;
            continue;
        };
        defer resp.deinit(alloc);

        if (resp.status != 200) {
            last_err = error.HttpStatusNotOk;
            continue;
        }

        const parsed = std.json.parseFromSlice(std.json.Value, alloc, resp.body, .{}) catch {
            last_err = error.InvalidJsonResponse;
            continue;
        };
        defer parsed.deinit();

        const root = parsed.value;
        if (root != .object) return error.InvalidJsonResponse;
        const err_code: i64 = if (root.object.get("error_code")) |ec|
            switch (ec) {
                .integer => |i| i,
                else => 0,
            }
        else
            0;
        if (err_code == 18012) return error.QrRateLimited;
        if (err_code != 0) return error.ZaloServerError;

        const data_val = root.object.get("data") orelse return error.MissingQrData;
        if (data_val != .object) return error.MissingQrData;
        const data = data_val.object;

        const b64_raw = getJsonString(data, "base64_qr") orelse return error.MissingQrImage;
        const b64_clean = stripDataUriPrefix(b64_raw);
        const dec_len = try std.base64.standard.Decoder.calcSizeForSlice(b64_clean);
        const png_bytes = try alloc.alloc(u8, dec_len);
        defer alloc.free(png_bytes);
        try std.base64.standard.Decoder.decode(png_bytes, b64_clean);

        var qr_img = try gzig.ImageData.decodePng(alloc, png_bytes);
        errdefer qr_img.deinit(alloc);

        const token_id = try alloc.dupe(u8, getJsonString(data, "token_id") orelse "");
        errdefer alloc.free(token_id);
        const chk_scan = try alloc.dupe(u8, getJsonString(data, "chk_wait_scan") orelse "");
        errdefer alloc.free(chk_scan);
        const chk_cfirm = try alloc.dupe(u8, getJsonString(data, "chk_wait_cfirm") orelse "");
        errdefer alloc.free(chk_cfirm);

        if (chk_scan.len == 0) return error.MissingScanUrl;

        const timeout_val: u64 = if (data.get("qr_timeout")) |tv|
            switch (tv) {
                .integer => |i| if (i > 0) @intCast(i) else 180,
                else => 180,
            }
        else
            180;

        return .{
            .token_id = token_id,
            .chk_wait_scan = chk_scan,
            .chk_wait_cfirm = chk_cfirm,
            .qr_timeout = timeout_val,
            .qr_image = qr_img,
        };
    }
    return last_err;
}

/// One long-poll step against `chk_wait_scan`.
pub fn pollScanOnce(alloc: std.mem.Allocator, io: std.Io, chk_wait_scan: []const u8) !ScanPollResult {
    const url = try std.fmt.allocPrint(alloc, "{s}&lang=vi", .{chk_wait_scan});
    defer alloc.free(url);

    var resp = httpGet(alloc, io, url, null) catch |err| {
        const msg = try std.fmt.allocPrint(alloc, "Lỗi mạng khi chờ quét QR: {s}", .{@errorName(err)});
        return .{ .failed = msg };
    };
    defer resp.deinit(alloc);

    if (resp.status == 408) return .waiting;
    if (resp.status != 200) {
        const msg = try std.fmt.allocPrint(alloc, "Máy chủ QR trả về HTTP {d}", .{resp.status});
        return .{ .failed = msg };
    }

    const parsed = std.json.parseFromSlice(std.json.Value, alloc, resp.body, .{}) catch return .waiting;
    defer parsed.deinit();
    if (parsed.value != .object) return .waiting;

    const code: i64 = if (parsed.value.object.get("error_code")) |ec|
        switch (ec) {
            .integer => |i| i,
            else => 0,
        }
    else
        0;
    if (code != 0) return .waiting;

    const data_val = parsed.value.object.get("data") orelse return .waiting;
    if (data_val == .null) return .waiting;

    var name: []const u8 = "Tài khoản Zalo";
    if (data_val == .object) {
        name = getJsonString(data_val.object, "display_name") orelse
            getJsonString(data_val.object, "displayName") orelse
            "Tài khoản Zalo";
    }
    return .{ .scanned = try alloc.dupe(u8, name) };
}

/// One long-poll step against `chk_wait_cfirm`.
pub fn pollConfirmOnce(alloc: std.mem.Allocator, io: std.Io, chk_wait_cfirm: []const u8) !ConfirmPollResult {
    var resp = httpGet(alloc, io, chk_wait_cfirm, null) catch |err| {
        const msg = try std.fmt.allocPrint(alloc, "Lỗi mạng khi chờ xác nhận: {s}", .{@errorName(err)});
        return .{ .failed = msg };
    };
    defer resp.deinit(alloc);

    if (resp.status == 408) return .waiting;
    if (resp.status != 200) {
        const msg = try std.fmt.allocPrint(alloc, "pc-status trả về HTTP {d}", .{resp.status});
        return .{ .failed = msg };
    }

    const parsed = std.json.parseFromSlice(std.json.Value, alloc, resp.body, .{}) catch return .waiting;
    defer parsed.deinit();
    if (parsed.value != .object) return .waiting;

    const code: i64 = if (parsed.value.object.get("error_code")) |ec|
        switch (ec) {
            .integer => |i| i,
            else => 0,
        }
    else
        0;
    if (code == 18012) return .waiting;
    if (code != 0) {
        const emsg = getJsonString(parsed.value.object, "error_message") orelse "Xác nhận bị từ chối hoặc hết hạn";
        return .{ .failed = try alloc.dupe(u8, emsg) };
    }

    var sek_slice: []const u8 = resp.zpw_sek orelse "";
    var display_name: []const u8 = "Người dùng Zalo";
    if (parsed.value.object.get("data")) |dv| {
        if (dv == .object) {
            if (sek_slice.len == 0) {
                sek_slice = getJsonString(dv.object, "zpw_sek") orelse
                    getJsonString(dv.object, "zpw_kt") orelse
                    getJsonString(dv.object, "token") orelse "";
            }
            display_name = getJsonString(dv.object, "display_name") orelse
                getJsonString(dv.object, "displayName") orelse display_name;
        }
    }

    return .{ .confirmed = .{
        .zpw_sek = try alloc.dupe(u8, sek_slice),
        .display_name = try alloc.dupe(u8, display_name),
    } };
}

fn getJsonString(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .string => |s| s,
        else => null,
    };
}

fn stripDataUriPrefix(s: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, s, " \t\r\n");
    if (std.mem.indexOf(u8, trimmed, "base64,")) |idx| {
        return trimmed[idx + 7 ..];
    }
    return trimmed;
}

test "urlEncode and cookie extraction match Zalo wire expectations" {
    const alloc = std.testing.allocator;
    const enc = try urlEncode(alloc, "[] a+b");
    defer alloc.free(enc);
    try std.testing.expectEqualStrings("%5B%5D%20a%2Bb", enc);

    const sek = extractCookieValue("zpw_sek=abc123.XYZ; Path=/; HttpOnly; Secure", "zpw_sek");
    try std.testing.expect(sek != null);
    try std.testing.expectEqualStrings("abc123.XYZ", sek.?);
    try std.testing.expectEqualStrings("YWJj", stripDataUriPrefix("data:image/png;base64,YWJj"));
}
