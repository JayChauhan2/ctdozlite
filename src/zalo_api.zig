//! Real Zalo PC authenticated REST API client in pure Zig 0.16.0:
//! - `fetchLoginInfo`: parses `zpw_enk`, `uid`, `send2me_id`, AND real `zpw_service_map_v3` hosts
//! - `fetchFriends`: multi-host failover across `zpw_service_map_v3.friend` + verified fallbacks
//! - `sendTextMessage`: POST `{chat_host}/api/message/sms`
//! - `saveSession` / `loadSession`: persists `gzig_session.json`

const std = @import("std");
const protocol = @import("protocol.zig");
const zalo_qr = @import("zalo_qr.zig");

pub const SESSION_FILE = "gzig_session.json";

pub const ZaloSession = struct {
    imei: []u8,
    computer_name: []u8,
    uid: []u8,
    display_name: []u8,
    send2me_id: []u8,
    zpw_sek: []u8,
    zpw_enk: []u8,
    secret_key: []u8,
    friend_host: []u8,
    chat_host: []u8,
    group_host: []u8,

    pub fn deinit(self: *ZaloSession, alloc: std.mem.Allocator) void {
        alloc.free(self.imei);
        alloc.free(self.computer_name);
        alloc.free(self.uid);
        alloc.free(self.display_name);
        alloc.free(self.send2me_id);
        alloc.free(self.zpw_sek);
        alloc.free(self.zpw_enk);
        alloc.free(self.secret_key);
        alloc.free(self.friend_host);
        alloc.free(self.chat_host);
        alloc.free(self.group_host);
    }

    pub fn clone(self: *const ZaloSession, alloc: std.mem.Allocator) !ZaloSession {
        return .{
            .imei = try alloc.dupe(u8, self.imei),
            .computer_name = try alloc.dupe(u8, self.computer_name),
            .uid = try alloc.dupe(u8, self.uid),
            .display_name = try alloc.dupe(u8, self.display_name),
            .send2me_id = try alloc.dupe(u8, self.send2me_id),
            .zpw_sek = try alloc.dupe(u8, self.zpw_sek),
            .zpw_enk = try alloc.dupe(u8, self.zpw_enk),
            .secret_key = try alloc.dupe(u8, self.secret_key),
            .friend_host = try alloc.dupe(u8, self.friend_host),
            .chat_host = try alloc.dupe(u8, self.chat_host),
            .group_host = try alloc.dupe(u8, self.group_host),
        };
    }
};

pub const FriendEntry = struct {
    user_id: []u8,
    display_name: []u8,
    status_text: []u8,
    is_online: bool,

    pub fn deinit(self: *FriendEntry, alloc: std.mem.Allocator) void {
        alloc.free(self.user_id);
        alloc.free(self.display_name);
        alloc.free(self.status_text);
    }
};

const USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ZaloPC/26.11.12 Chrome/128.0.0.0 Electron/32.0.0 Safari/537.36";

fn unixNowSec(io: std.Io) i64 {
    const ts = std.Io.Clock.real.now(io);
    return @intCast(@divTrunc(ts.nanoseconds, std.time.ns_per_s));
}

fn unixNowMs(io: std.Io) u64 {
    const ts = std.Io.Clock.real.now(io);
    return @intCast(@max(@as(i128, 1), @divTrunc(ts.nanoseconds, std.time.ns_per_ms)));
}

pub fn httpPostForm(
    alloc: std.mem.Allocator,
    io: std.Io,
    url: []const u8,
    cookie_header: []const u8,
    form_body: []const u8,
) !zalo_qr.HttpResponse {
    var client: std.http.Client = .{
        .allocator = alloc,
        .io = io,
    };
    defer client.deinit();

    const uri = try std.Uri.parse(url);
    const extra = [_]std.http.Header{
        .{ .name = "Origin", .value = "https://chat.zalo.me" },
        .{ .name = "Referer", .value = "https://chat.zalo.me/" },
        .{ .name = "Accept", .value = "application/json, text/plain, */*" },
        .{ .name = "Content-Type", .value = "application/x-www-form-urlencoded" },
        .{ .name = "Cookie", .value = cookie_header },
    };

    var req = try client.request(.POST, uri, .{
        .headers = .{
            .user_agent = .{ .override = USER_AGENT },
        },
        .extra_headers = &extra,
        .keep_alive = false,
    });
    defer req.deinit();

    req.transfer_encoding = .{ .content_length = form_body.len };
    var body_writer = try req.sendBodyUnflushed(&.{});
    try body_writer.writer.writeAll(form_body);
    try body_writer.end();
    if (req.connection) |conn| try conn.flush();

    var redirect_buf: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(&redirect_buf);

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

    return .{
        .status = @intFromEnum(response.head.status),
        .body = body,
        .zpw_sek = null,
    };
}

/// `GET /api/login/getLoginInfo` — turns `zpw_sek` into `zpw_enk`, `uid`, `send2me_id`, and service hosts.
pub fn fetchLoginInfo(
    alloc: std.mem.Allocator,
    io: std.Io,
    imei: []const u8,
    computer_name: []const u8,
    zpw_sek: []const u8,
    fallback_name: []const u8,
) !ZaloSession {
    const ts = unixNowSec(io);
    const payload = try std.fmt.allocPrint(
        alloc,
        "{{\"imei\":\"{s}\",\"computer_name\":\"{s}\",\"language\":\"vi\",\"ts\":{d}}}",
        .{ imei, computer_name, ts },
    );
    defer alloc.free(payload);

    var pc = try protocol.ParamCipher.init(alloc, protocol.ZPW_TYPE, imei, ts, "9f4a2c1e8b");
    defer pc.deinit(alloc);

    const enc_b64 = try pc.encryptPayloadB64(alloc, payload);
    defer alloc.free(enc_b64);

    const sig = try pc.computeSignKey(alloc, "getlogininfo", protocol.ZPW_TYPE, protocol.ZPW_VER, enc_b64);

    const q_params = [_]protocol.SignParam{
        .{ .key = "client_version", .val = protocol.ZPW_VER },
        .{ .key = "enc_ver", .val = "v2" },
        .{ .key = "params", .val = enc_b64 },
        .{ .key = "signkey", .val = &sig },
        .{ .key = "type", .val = protocol.ZPW_TYPE },
        .{ .key = "zcid", .val = pc.zcid },
        .{ .key = "zcid_ext", .val = pc.zcid_ext },
    };
    var q_buf: std.ArrayList(u8) = .empty;
    defer q_buf.deinit(alloc);
    for (q_params, 0..) |p, idx| {
        if (idx > 0) try q_buf.append(alloc, '&');
        try q_buf.appendSlice(alloc, p.key);
        try q_buf.append(alloc, '=');
        const enc = try zalo_qr.urlEncode(alloc, p.val);
        defer alloc.free(enc);
        try q_buf.appendSlice(alloc, enc);
    }

    const cookie = try std.fmt.allocPrint(alloc, "zpw_sek={s}", .{zpw_sek});
    defer alloc.free(cookie);

    const hosts = [_][]const u8{ "https://wpa.zaloapp.com", "https://wpa.chat.zalo.me" };
    var last_err: anyerror = error.LoginInfoFailed;

    for (hosts) |host| {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/login/getLoginInfo?{s}&nretry=0", .{ host, q_buf.items });
        defer alloc.free(url);

        var resp = zalo_qr.httpGet(alloc, io, url, cookie) catch |err| {
            last_err = err;
            continue;
        };
        defer resp.deinit(alloc);
        if (resp.status != 200) {
            last_err = error.HttpStatusNotOk;
            continue;
        }

        const parsed_outer = std.json.parseFromSlice(std.json.Value, alloc, resp.body, .{}) catch {
            last_err = error.InvalidJsonResponse;
            continue;
        };
        defer parsed_outer.deinit();

        const root = parsed_outer.value;
        if (root != .object) continue;

        var decrypted_json_buf: ?[]u8 = null;
        defer if (decrypted_json_buf) |b| alloc.free(b);
        var parsed_inner: ?std.json.Parsed(std.json.Value) = null;
        defer if (parsed_inner) |*pi| pi.deinit();

        var data_obj: ?std.json.ObjectMap = null;
        if (root.object.get("data")) |dv| {
            switch (dv) {
                .string => |enc_str| {
                    if (protocol.decodeAesB64(alloc, &pc.encrypt_key, enc_str)) |dec_bytes| {
                        decrypted_json_buf = dec_bytes;
                        if (std.json.parseFromSlice(std.json.Value, alloc, dec_bytes, .{})) |pi| {
                            parsed_inner = pi;
                            if (pi.value == .object) {
                                if (pi.value.object.get("data")) |inner_d| {
                                    if (inner_d == .object) data_obj = inner_d.object;
                                } else {
                                    data_obj = pi.value.object;
                                }
                            }
                        } else |_| {}
                    } else |_| {}
                },
                .object => |o| data_obj = o,
                else => {},
            }
        }

        const cfg = data_obj orelse {
            last_err = error.MissingLoginInfoData;
            continue;
        };

        const zpw_enk = getStr(cfg, "zpw_enk") orelse "";
        if (zpw_enk.len == 0) {
            last_err = error.MissingZpwEnk;
            continue;
        }

        const uid = getStrOrNum(alloc, cfg, "uid") orelse
            getStrOrNum(alloc, cfg, "userId") orelse
            try alloc.dupe(u8, "");
        errdefer alloc.free(uid);

        const send2me = getStrOrNum(alloc, cfg, "send2me_id") orelse try alloc.dupe(u8, "");
        errdefer alloc.free(send2me);

        var disp: []const u8 = getStr(cfg, "display_name") orelse fallback_name;
        if (cfg.get("account")) |acc| {
            if (acc == .object) {
                if (getStr(acc.object, "display_name")) |dn| {
                    if (dn.len > 0) disp = dn;
                }
            }
        }

        // Extract real `zpw_service_map_v3` hosts returned by Zalo server!
        const friend_host = extractServiceHost(alloc, cfg, "friend") orelse try alloc.dupe(u8, "https://tt-friend-wpa.api.zaloapp.com");
        errdefer alloc.free(friend_host);
        const chat_host = extractServiceHost(alloc, cfg, "chat") orelse try alloc.dupe(u8, "https://tt-chat3-wpa.api.zaloapp.com");
        errdefer alloc.free(chat_host);
        const group_host = extractServiceHost(alloc, cfg, "group") orelse try alloc.dupe(u8, "https://tt-group-wpa.api.zaloapp.com");
        errdefer alloc.free(group_host);

        const secret_key = try protocol.parseSecretKey(alloc, zpw_enk);
        errdefer alloc.free(secret_key);

        return .{
            .imei = try alloc.dupe(u8, imei),
            .computer_name = try alloc.dupe(u8, computer_name),
            .uid = uid,
            .display_name = try alloc.dupe(u8, if (disp.len > 0) disp else "Zalo User"),
            .send2me_id = send2me,
            .zpw_sek = try alloc.dupe(u8, resp.zpw_sek orelse zpw_sek),
            .zpw_enk = try alloc.dupe(u8, zpw_enk),
            .secret_key = secret_key,
            .friend_host = friend_host,
            .chat_host = chat_host,
            .group_host = group_host,
        };
    }

    return last_err;
}

fn extractServiceHost(alloc: std.mem.Allocator, cfg: std.json.ObjectMap, key: []const u8) ?[]u8 {
    const sm_val = cfg.get("zpw_service_map_v3") orelse cfg.get("zpw_service_map_new") orelse return null;
    if (sm_val != .object) return null;
    const entry = sm_val.object.get(key) orelse return null;
    const raw_url: []const u8 = switch (entry) {
        .string => |s| s,
        .array => |a| if (a.items.len > 0 and a.items[0] == .string) a.items[0].string else return null,
        else => return null,
    };
    const trimmed = std.mem.trimEnd(u8, std.mem.trim(u8, raw_url, " \t"), "/");
    if (trimmed.len == 0) return null;
    if (std.mem.startsWith(u8, trimmed, "http://") or std.mem.startsWith(u8, trimmed, "https://")) {
        return alloc.dupe(u8, trimmed) catch null;
    }
    return std.fmt.allocPrint(alloc, "https://{s}", .{trimmed}) catch null;
}

/// `GET {friend_host}/api/social/friend/getfriends` with multi-host failover!
pub fn fetchFriends(
    alloc: std.mem.Allocator,
    io: std.Io,
    sess: *const ZaloSession,
) !std.ArrayList(FriendEntry) {
    const body_json = try std.fmt.allocPrint(
        alloc,
        "{{\"incInvalid\":1,\"page\":1,\"count\":200,\"avatar_size\":160,\"actiontime\":0,\"imei\":\"{s}\"}}",
        .{sess.imei},
    );
    defer alloc.free(body_json);

    const enc_b64 = try protocol.encodeAesB64(alloc, sess.secret_key, body_json);
    defer alloc.free(enc_b64);
    const enc_param = try zalo_qr.urlEncode(alloc, enc_b64);
    defer alloc.free(enc_param);

    const cookie = try std.fmt.allocPrint(alloc, "zpw_sek={s}", .{sess.zpw_sek});
    defer alloc.free(cookie);

    const candidate_hosts = [_][]const u8{
        sess.friend_host,
        "https://tt-friend-wpa.api.zaloapp.com",
        "https://tt-friend-wpa.chat.zalo.me",
        "https://tt-profile-wpa.chat.zalo.me",
    };

    var last_err: anyerror = error.HttpStatusNotOk;
    for (candidate_hosts, 0..) |host, hi| {
        if (host.len == 0) continue;
        // Skip duplicate of sess.friend_host
        if (hi > 0 and std.mem.eql(u8, host, sess.friend_host)) continue;

        const url = try std.fmt.allocPrint(
            alloc,
            "{s}/api/social/friend/getfriends?zpw_ver={s}&zpw_type={s}&params={s}",
            .{ host, protocol.ZPW_VER, protocol.ZPW_TYPE, enc_param },
        );
        defer alloc.free(url);

        var resp = zalo_qr.httpGet(alloc, io, url, cookie) catch |err| {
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

        var dec_buf: ?[]u8 = null;
        defer if (dec_buf) |b| alloc.free(b);
        var parsed_dec: ?std.json.Parsed(std.json.Value) = null;
        defer if (parsed_dec) |*p| p.deinit();

        var list_val: ?std.json.Value = null;
        if (parsed.value == .object) {
            if (parsed.value.object.get("data")) |dv| {
                switch (dv) {
                    .string => |enc_str| {
                        const dec = protocol.decodeAesB64(alloc, sess.secret_key, enc_str) catch {
                            last_err = error.DecryptFailed;
                            continue;
                        };
                        dec_buf = dec;
                        const pd = std.json.parseFromSlice(std.json.Value, alloc, dec, .{}) catch {
                            last_err = error.InvalidJsonResponse;
                            continue;
                        };
                        parsed_dec = pd;
                        if (pd.value == .object) {
                            list_val = pd.value.object.get("data") orelse pd.value.object.get("friends") orelse pd.value;
                        } else {
                            list_val = pd.value;
                        }
                    },
                    else => list_val = dv,
                }
            }
        }

        var out: std.ArrayList(FriendEntry) = .empty;
        errdefer {
            for (out.items) |*f| f.deinit(alloc);
            out.deinit(alloc);
        }

        const arr_opt: ?[]std.json.Value = if (list_val) |lv| switch (lv) {
            .array => |a| a.items,
            .object => |o| if (o.get("friends")) |fr| (if (fr == .array) fr.array.items else null) else null,
            else => null,
        } else null;

        if (arr_opt) |items| {
            for (items) |item| {
                if (item != .object) continue;
                const o = item.object;
                const uid_str = getStrOrNum(alloc, o, "userId") orelse continue;
                errdefer alloc.free(uid_str);
                const name_raw = getStr(o, "displayName") orelse getStr(o, "zaloName") orelse getStr(o, "username") orelse "Zalo User";
                const status_raw = getStr(o, "status") orelse "";
                const is_on = if (o.get("isOnline")) |onv| switch (onv) {
                    .integer => |i| i != 0,
                    .bool => |b| b,
                    else => false,
                } else false;

                try out.append(alloc, .{
                    .user_id = uid_str,
                    .display_name = try alloc.dupe(u8, name_raw),
                    .status_text = try alloc.dupe(u8, status_raw),
                    .is_online = is_on,
                });
            }
        }
        return out;
    }

    return last_err;
}

/// `POST {chat_host}/api/message/sms` — sends a REAL encrypted 1-1 message on Zalo!
pub fn sendTextMessage(
    alloc: std.mem.Allocator,
    io: std.Io,
    sess: *const ZaloSession,
    to_id: []const u8,
    message: []const u8,
) !void {
    const client_id = unixNowMs(io);
    var esc: std.ArrayList(u8) = .empty;
    defer esc.deinit(alloc);
    for (message) |c| {
        switch (c) {
            '"' => try esc.appendSlice(alloc, "\\\""),
            '\\' => try esc.appendSlice(alloc, "\\\\"),
            '\n' => try esc.appendSlice(alloc, "\\n"),
            '\r' => try esc.appendSlice(alloc, "\\r"),
            '\t' => try esc.appendSlice(alloc, "\\t"),
            else => try esc.append(alloc, c),
        }
    }

    const body_json = try std.fmt.allocPrint(
        alloc,
        "{{\"toid\":\"{s}\",\"message\":\"{s}\",\"clientId\":{d},\"imei\":\"{s}\"}}",
        .{ to_id, esc.items, client_id, sess.imei },
    );
    defer alloc.free(body_json);

    const enc_b64 = try protocol.encodeAesB64(alloc, sess.secret_key, body_json);
    defer alloc.free(enc_b64);
    const enc_param = try zalo_qr.urlEncode(alloc, enc_b64);
    defer alloc.free(enc_param);

    const form = try std.fmt.allocPrint(alloc, "params={s}", .{enc_param});
    defer alloc.free(form);

    const cookie = try std.fmt.allocPrint(alloc, "zpw_sek={s}", .{sess.zpw_sek});
    defer alloc.free(cookie);

    const chat_hosts = [_][]const u8{
        sess.chat_host,
        "https://tt-chat3-wpa.api.zaloapp.com",
        "https://tt-chat3-wpa.chat.zalo.me",
    };

    var last_err: anyerror = error.HttpStatusNotOk;
    for (chat_hosts, 0..) |host, hi| {
        if (host.len == 0) continue;
        if (hi > 0 and std.mem.eql(u8, host, sess.chat_host)) continue;

        const url = try std.fmt.allocPrint(
            alloc,
            "{s}/api/message/sms?zpw_ver={s}&zpw_type={s}",
            .{ host, protocol.ZPW_VER, protocol.ZPW_TYPE },
        );
        defer alloc.free(url);

        var resp = httpPostForm(alloc, io, url, cookie, form) catch |err| {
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
        if (parsed.value == .object) {
            if (parsed.value.object.get("error_code")) |ec| {
                if (ec == .integer and ec.integer != 0) return error.ZaloSendRejected;
            }
        }
        return;
    }
    return last_err;
}

/// Persist authenticated session (including discovered service hosts) to `gzig_session.json`.
pub fn saveSession(alloc: std.mem.Allocator, io: std.Io, sess: *const ZaloSession) !void {
    const content = try std.fmt.allocPrint(
        alloc,
        "{{\"imei\":\"{s}\",\"computer_name\":\"{s}\",\"uid\":\"{s}\",\"display_name\":\"{s}\",\"send2me_id\":\"{s}\",\"zpw_sek\":\"{s}\",\"zpw_enk\":\"{s}\",\"friend_host\":\"{s}\",\"chat_host\":\"{s}\",\"group_host\":\"{s}\"}}",
        .{
            sess.imei,
            sess.computer_name,
            sess.uid,
            sess.display_name,
            sess.send2me_id,
            sess.zpw_sek,
            sess.zpw_enk,
            sess.friend_host,
            sess.chat_host,
            sess.group_host,
        },
    );
    defer alloc.free(content);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = SESSION_FILE, .data = content });
}

/// Load `gzig_session.json` if present.
pub fn loadSession(alloc: std.mem.Allocator, io: std.Io) ?ZaloSession {
    const raw = std.Io.Dir.cwd().readFileAlloc(io, SESSION_FILE, alloc, .limited(64 * 1024)) catch return null;
    defer alloc.free(raw);
    const parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch return null;
    defer parsed.deinit();
    if (parsed.value != .object) return null;
    const o = parsed.value.object;
    const sek = getStr(o, "zpw_sek") orelse return null;
    const enk = getStr(o, "zpw_enk") orelse return null;
    if (sek.len == 0 or enk.len == 0) return null;

    const secret_key = protocol.parseSecretKey(alloc, enk) catch return null;
    return .{
        .imei = alloc.dupe(u8, getStr(o, "imei") orelse "gzig-imei") catch return null,
        .computer_name = alloc.dupe(u8, getStr(o, "computer_name") orelse "ctdozlite-gzig") catch return null,
        .uid = alloc.dupe(u8, getStr(o, "uid") orelse "") catch return null,
        .display_name = alloc.dupe(u8, getStr(o, "display_name") orelse "Zalo") catch return null,
        .send2me_id = alloc.dupe(u8, getStr(o, "send2me_id") orelse "") catch return null,
        .zpw_sek = alloc.dupe(u8, sek) catch return null,
        .zpw_enk = alloc.dupe(u8, enk) catch return null,
        .secret_key = secret_key,
        .friend_host = alloc.dupe(u8, getStr(o, "friend_host") orelse "https://tt-friend-wpa.api.zaloapp.com") catch return null,
        .chat_host = alloc.dupe(u8, getStr(o, "chat_host") orelse "https://tt-chat3-wpa.api.zaloapp.com") catch return null,
        .group_host = alloc.dupe(u8, getStr(o, "group_host") orelse "https://tt-group-wpa.api.zaloapp.com") catch return null,
    };
}

fn getStr(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn getStrOrNum(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) ?[]u8 {
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .string => |s| alloc.dupe(u8, s) catch null,
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}) catch null,
        else => null,
    };
}
