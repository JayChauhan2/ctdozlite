//! Zalo PC protocol & crypto core ported from ctdozlite (Rust) to pure Zig 0.16.0.
//! Zero third-party dependencies — uses only `std.crypto`, `std.base64`, and `std.mem`.

const std = @import("std");
const Aes128 = std.crypto.core.aes.Aes128;
const Aes256 = std.crypto.core.aes.Aes256;
const Md5 = std.crypto.hash.Md5;

pub const ZPW_VER: []const u8 = "697";
pub const ZPW_TYPE: []const u8 = "30";

/// `zsecureSecrets().getParamCipherKey()` — 32 ASCII bytes used as AES-256 key.
pub const PARAM_CIPHER_KEY: *const [32]u8 = "3FC4F0D2AB50057BCE0D90D9187A22B1";

/// Decoded Zalo WebSocket binary frame: `u8 version | u16 LE cmd | u8 sub_cmd | body`.
pub const Frame = struct {
    version: u8,
    cmd: u16,
    sub_cmd: u8,
    body: []const u8,
};

/// Client-side Privacy Guard switches ported from `ctdozlite/src/session.rs`.
pub const PrivacyConfig = struct {
    block_typing: bool = true,
    block_delivered: bool = false,
    block_seen: bool = true,

    pub fn isUrlBlocked(self: PrivacyConfig, url: []const u8) bool {
        if (self.block_typing and
            (std.mem.indexOf(u8, url, "/api/message/typing") != null or
                std.mem.indexOf(u8, url, "/api/group/typing") != null))
        {
            return true;
        }
        if (self.block_delivered and
            (std.mem.indexOf(u8, url, "/api/message/delivered") != null or
                std.mem.indexOf(u8, url, "/api/group/delivered") != null or
                std.mem.indexOf(u8, url, "/api/e2ee/pc/t/message/delivered") != null))
        {
            return true;
        }
        if (self.block_seen and
            (std.mem.indexOf(u8, url, "/api/message/seen") != null or
                std.mem.indexOf(u8, url, "/api/group/seen") != null or
                std.mem.indexOf(u8, url, "/api/e2ee/pc/t/message/seen") != null or
                std.mem.indexOf(u8, url, "/api/e2ee/pc/t/group/seen") != null))
        {
            return true;
        }
        return false;
    }

    pub fn activeCount(self: PrivacyConfig) u8 {
        var c: u8 = 0;
        if (self.block_typing) c += 1;
        if (self.block_delivered) c += 1;
        if (self.block_seen) c += 1;
        return c;
    }
};

/// Encode one Zalo WebSocket binary frame (`src/socket.rs::encode_frame`).
pub fn encodeFrame(
    alloc: std.mem.Allocator,
    cmd: u16,
    sub_cmd: u8,
    version: u8,
    body: []const u8,
) ![]u8 {
    var out = try alloc.alloc(u8, 4 + body.len);
    out[0] = version;
    std.mem.writeInt(u16, out[1..3], cmd, .little);
    out[3] = sub_cmd;
    if (body.len > 0) {
        @memcpy(out[4..], body);
    }
    return out;
}

/// Decode one Zalo WebSocket binary frame (`src/socket.rs::decode_frame`).
pub fn decodeFrame(buf: []const u8) ?Frame {
    if (buf.len < 4) return null;
    return .{
        .version = buf[0],
        .cmd = std.mem.readInt(u16, buf[1..3], .little),
        .sub_cmd = buf[3],
        .body = buf[4..],
    };
}

/// Tolerant `decodeURIComponent` matching `src/socket.rs::percent_decode`.
pub fn percentDecode(alloc: std.mem.Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.ensureTotalCapacity(alloc, input.len);

    var i: usize = 0;
    while (i < input.len) {
        if (input[i] == '%' and i + 2 < input.len) {
            if (hexVal(input[i + 1])) |hi| {
                if (hexVal(input[i + 2])) |lo| {
                    try out.append(alloc, (hi << 4) | lo);
                    i += 3;
                    continue;
                }
            }
        }
        try out.append(alloc, input[i]);
        i += 1;
    }
    return out.toOwnedSlice(alloc);
}

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

/// Compute MD5 hex uppercase (32 ASCII bytes).
pub fn md5HexUpper(input: []const u8) [32]u8 {
    return md5HexWithCase(input, "0123456789ABCDEF");
}

/// Compute MD5 hex lowercase (32 ASCII bytes) — matches `src/crypto.rs::md5_hex`.
pub fn md5HexLower(input: []const u8) [32]u8 {
    return md5HexWithCase(input, "0123456789abcdef");
}

fn md5HexWithCase(input: []const u8, digits: *const [16]u8) [32]u8 {
    var digest: [Md5.digest_length]u8 = undefined;
    Md5.hash(input, &digest, .{});
    var out: [32]u8 = undefined;
    for (digest, 0..) |b, idx| {
        out[idx * 2] = digits[b >> 4];
        out[idx * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

/// Key-value pair for Zalo `getSignKey(tag, params)`.
pub const SignParam = struct {
    key: []const u8,
    val: []const u8,
};

/// `getSignKey(tag, params)` = `md5("zsecure" + tag + sorted_values_concat)`.
/// Exact port of `ctdozlite/src/crypto.rs::sign_key`.
pub fn signKey(alloc: std.mem.Allocator, tag: []const u8, params: []const SignParam) ![32]u8 {
    const sorted = try alloc.dupe(SignParam, params);
    defer alloc.free(sorted);
    std.mem.sort(SignParam, sorted, {}, struct {
        fn lessThan(_: void, a: SignParam, b: SignParam) bool {
            return std.mem.order(u8, a.key, b.key) == .lt;
        }
    }.lessThan);

    var h = Md5.init(.{});
    h.update("zsecure");
    h.update(tag);
    for (sorted) |p| {
        h.update(p.val);
    }
    var digest: [Md5.digest_length]u8 = undefined;
    h.final(&digest);

    const digits = "0123456789abcdef";
    var out: [32]u8 = undefined;
    for (digest, 0..) |b, idx| {
        out[idx * 2] = digits[b >> 4];
        out[idx * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

/// Derive the 32-byte `ParamCipher` v2 AES key (`src/param_cipher.rs::ParamCipher::new`).
pub fn deriveEncryptKey(zcid: []const u8, zcid_ext: []const u8) ![32]u8 {
    if (zcid.len < 24) return error.ZcidTooShort;

    const md5_upper = md5HexUpper(zcid_ext);
    var out: [32]u8 = undefined;

    for (0..8) |i| {
        out[i] = md5_upper[i * 2];
    }
    for (0..12) |i| {
        out[8 + i] = zcid[i * 2];
    }
    const odd_count = zcid.len / 2;
    if (odd_count < 12) return error.ZcidTooShort;
    for (0..12) |i| {
        const odd_idx = (odd_count - 1 - i) * 2 + 1;
        out[20 + i] = zcid[odd_idx];
    }
    return out;
}

/// AES-128-CBC or AES-256-CBC with zero IV and PKCS#7 padding (`src/crypto.rs::encode_aes`).
pub fn aesCbcEncryptZeroIv(
    alloc: std.mem.Allocator,
    key: []const u8,
    plaintext: []const u8,
) ![]u8 {
    if (key.len != 16 and key.len != 32) return error.InvalidKeyLength;

    const pad_len: usize = 16 - (plaintext.len % 16);
    const total_len = plaintext.len + pad_len;
    var out = try alloc.alloc(u8, total_len);
    errdefer alloc.free(out);

    var prev_block: [16]u8 = @splat(0);
    var offset: usize = 0;

    if (key.len == 32) {
        const enc = Aes256.initEnc(key[0..32].*);
        while (offset < total_len) : (offset += 16) {
            var block: [16]u8 = undefined;
            for (0..16) |j| {
                const pos = offset + j;
                const plain_byte: u8 = if (pos < plaintext.len) plaintext[pos] else @intCast(pad_len);
                block[j] = plain_byte ^ prev_block[j];
            }
            var cipher_block: [16]u8 = undefined;
            enc.encrypt(&cipher_block, &block);
            @memcpy(out[offset .. offset + 16], &cipher_block);
            prev_block = cipher_block;
        }
    } else {
        const enc = Aes128.initEnc(key[0..16].*);
        while (offset < total_len) : (offset += 16) {
            var block: [16]u8 = undefined;
            for (0..16) |j| {
                const pos = offset + j;
                const plain_byte: u8 = if (pos < plaintext.len) plaintext[pos] else @intCast(pad_len);
                block[j] = plain_byte ^ prev_block[j];
            }
            var cipher_block: [16]u8 = undefined;
            enc.encrypt(&cipher_block, &block);
            @memcpy(out[offset .. offset + 16], &cipher_block);
            prev_block = cipher_block;
        }
    }
    return out;
}

/// AES-128-CBC or AES-256-CBC decrypt with zero IV and PKCS#7 unpadding (`src/crypto.rs::decode_aes`).
pub fn aesCbcDecryptZeroIv(
    alloc: std.mem.Allocator,
    key: []const u8,
    ciphertext: []const u8,
) ![]u8 {
    if (key.len != 16 and key.len != 32) return error.InvalidKeyLength;
    if (ciphertext.len == 0 or (ciphertext.len % 16) != 0) {
        return error.InvalidCiphertextLength;
    }

    var buf = try alloc.alloc(u8, ciphertext.len);
    errdefer alloc.free(buf);

    var prev_block: [16]u8 = @splat(0);
    var offset: usize = 0;

    if (key.len == 32) {
        const dec = Aes256.initDec(key[0..32].*);
        while (offset < ciphertext.len) : (offset += 16) {
            var cipher_block: [16]u8 = undefined;
            @memcpy(&cipher_block, ciphertext[offset .. offset + 16]);
            var dec_block: [16]u8 = undefined;
            dec.decrypt(&dec_block, &cipher_block);
            for (0..16) |j| buf[offset + j] = dec_block[j] ^ prev_block[j];
            prev_block = cipher_block;
        }
    } else {
        const dec = Aes128.initDec(key[0..16].*);
        while (offset < ciphertext.len) : (offset += 16) {
            var cipher_block: [16]u8 = undefined;
            @memcpy(&cipher_block, ciphertext[offset .. offset + 16]);
            var dec_block: [16]u8 = undefined;
            dec.decrypt(&dec_block, &cipher_block);
            for (0..16) |j| buf[offset + j] = dec_block[j] ^ prev_block[j];
            prev_block = cipher_block;
        }
    }

    const pad_len = buf[buf.len - 1];
    if (pad_len == 0 or pad_len > 16 or pad_len > buf.len) {
        return error.InvalidPkcs7Padding;
    }
    for (buf[buf.len - pad_len ..]) |b| {
        if (b != pad_len) return error.InvalidPkcs7Padding;
    }

    const plain_len = buf.len - pad_len;
    const trimmed = try alloc.alloc(u8, plain_len);
    @memcpy(trimmed, buf[0..plain_len]);
    alloc.free(buf);
    return trimmed;
}

/// Base64-encoded AES-CBC (128/256, zero IV, PKCS#7) — exact `encode_aes` from `src/crypto.rs`.
pub fn encodeAesB64(alloc: std.mem.Allocator, key: []const u8, text: []const u8) ![]u8 {
    const raw = try aesCbcEncryptZeroIv(alloc, key, text);
    defer alloc.free(raw);
    const enc_len = std.base64.standard.Encoder.calcSize(raw.len);
    const out = try alloc.alloc(u8, enc_len);
    _ = std.base64.standard.Encoder.encode(out, raw);
    return out;
}

/// Inverse of `encodeAesB64` — exact `decode_aes` from `src/crypto.rs`.
pub fn decodeAesB64(alloc: std.mem.Allocator, key: []const u8, b64: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, b64, " \t\r\n");
    const dec_len = try std.base64.standard.Decoder.calcSizeForSlice(trimmed);
    const raw = try alloc.alloc(u8, dec_len);
    defer alloc.free(raw);
    try std.base64.standard.Decoder.decode(raw, trimmed);
    return aesCbcDecryptZeroIv(alloc, key, raw);
}

/// Parse secret key (raw 16/32B or Base64-encoded 16/32B) — matches `src/crypto.rs::parse_secret_key`.
pub fn parseSecretKey(alloc: std.mem.Allocator, zpw_enk: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, zpw_enk, " \t\r\n");
    if (trimmed.len == 16 or trimmed.len == 32) {
        return alloc.dupe(u8, trimmed);
    }
    if (std.base64.standard.Decoder.calcSizeForSlice(trimmed)) |dec_len| {
        if (dec_len == 16 or dec_len == 32) {
            const raw = try alloc.alloc(u8, dec_len);
            errdefer alloc.free(raw);
            if (std.base64.standard.Decoder.decode(raw, trimmed)) |_| {
                return raw;
            } else |_| {
                alloc.free(raw);
            }
        }
    } else |_| {}
    return alloc.dupe(u8, trimmed);
}

/// Encode bytes as uppercase contiguous hex (for `zcid`).
pub fn encodeHexUpper(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const digits = "0123456789ABCDEF";
    var out = try alloc.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

/// Format first `max_bytes` of a byte slice into uppercase spaced hex (for Wire Inspector).
pub fn formatHexPreview(alloc: std.mem.Allocator, bytes: []const u8, max_bytes: usize) ![]u8 {
    const n = @min(bytes.len, max_bytes);
    const digits = "0123456789ABCDEF";
    const extra: usize = if (bytes.len > max_bytes) 4 else 0;
    const out_len = if (n == 0) 0 else n * 3 - 1 + extra;
    var out = try alloc.alloc(u8, out_len);
    var pos: usize = 0;
    for (bytes[0..n], 0..) |b, i| {
        if (i > 0) {
            out[pos] = ' ';
            pos += 1;
        }
        out[pos] = digits[b >> 4];
        out[pos + 1] = digits[b & 0x0F];
        pos += 2;
    }
    if (bytes.len > max_bytes) {
        @memcpy(out[pos .. pos + 4], " ...");
    }
    return out;
}

/// ParamCipher v2 request builder (`src/param_cipher.rs::ParamCipher`).
pub const ParamCipher = struct {
    zcid: []u8,
    zcid_ext: []const u8,
    encrypt_key: [32]u8,

    pub fn init(
        alloc: std.mem.Allocator,
        api_type: []const u8,
        imei: []const u8,
        first_launch_ts: i64,
        zcid_ext: []const u8,
    ) !ParamCipher {
        const plain = try std.fmt.allocPrint(alloc, "{s},{s},{d}", .{ api_type, imei, first_launch_ts });
        defer alloc.free(plain);
        const raw = try aesCbcEncryptZeroIv(alloc, PARAM_CIPHER_KEY, plain);
        defer alloc.free(raw);
        const zcid = try encodeHexUpper(alloc, raw);
        errdefer alloc.free(zcid);
        const key = try deriveEncryptKey(zcid, zcid_ext);
        return .{
            .zcid = zcid,
            .zcid_ext = zcid_ext,
            .encrypt_key = key,
        };
    }

    pub fn deinit(self: *ParamCipher, alloc: std.mem.Allocator) void {
        alloc.free(self.zcid);
    }

    pub fn encryptPayloadB64(self: *const ParamCipher, alloc: std.mem.Allocator, json_payload: []const u8) ![]u8 {
        return encodeAesB64(alloc, &self.encrypt_key, json_payload);
    }

    pub fn computeSignKey(
        self: *const ParamCipher,
        alloc: std.mem.Allocator,
        tag: []const u8,
        api_type: []const u8,
        api_version: []const u8,
        encrypted_params: []const u8,
    ) ![32]u8 {
        const params = [_]SignParam{
            .{ .key = "client_version", .val = api_version },
            .{ .key = "enc_ver", .val = "v2" },
            .{ .key = "params", .val = encrypted_params },
            .{ .key = "type", .val = api_type },
            .{ .key = "zcid", .val = self.zcid },
            .{ .key = "zcid_ext", .val = self.zcid_ext },
        };
        return signKey(alloc, tag, &params);
    }
};

test "Zalo WebSocket binary frame encode/decode round-trip" {
    const alloc = std.testing.allocator;
    const payload = "{\"msg\":\"Xin chào GZig!\",\"clientId\":1797857400}";
    const wire = try encodeFrame(alloc, 501, 1, 1, payload);
    defer alloc.free(wire);

    try std.testing.expectEqual(@as(u8, 1), wire[0]);
    try std.testing.expectEqual(@as(u8, 0xF5), wire[1]);
    try std.testing.expectEqual(@as(u8, 0x01), wire[2]);
    try std.testing.expectEqual(@as(u8, 1), wire[3]);

    const decoded = decodeFrame(wire).?;
    try std.testing.expectEqual(@as(u8, 1), decoded.version);
    try std.testing.expectEqual(@as(u16, 501), decoded.cmd);
    try std.testing.expectEqual(@as(u8, 1), decoded.sub_cmd);
    try std.testing.expectEqualStrings(payload, decoded.body);
    try std.testing.expect(decodeFrame(wire[0..3]) == null);
}

test "ParamCipher v2 full pipeline: zcid, key derivation, AES-128/256 Base64, signKey" {
    const alloc = std.testing.allocator;
    var pc = try ParamCipher.init(alloc, ZPW_TYPE, "test-imei-gzig-001", 1797857400, "9f4a2c1e8b");
    defer pc.deinit(alloc);

    const payload = "{\"type\":30,\"msg\":\"GZig zero-dep Zalo crypto\"}";
    const enc_b64 = try pc.encryptPayloadB64(alloc, payload);
    defer alloc.free(enc_b64);

    const dec = try decodeAesB64(alloc, &pc.encrypt_key, enc_b64);
    defer alloc.free(dec);
    try std.testing.expectEqualStrings(payload, dec);

    const sig = try pc.computeSignKey(alloc, "getlogininfo", ZPW_TYPE, ZPW_VER, enc_b64);
    try std.testing.expectEqual(@as(usize, 32), sig.len);

    // AES-128-CBC round-trip
    const key128 = "0123456789ABCDEF";
    const b128 = try encodeAesB64(alloc, key128, "AES-128 Zalo");
    defer alloc.free(b128);
    const p128 = try decodeAesB64(alloc, key128, b128);
    defer alloc.free(p128);
    try std.testing.expectEqualStrings("AES-128 Zalo", p128);
}

test "PrivacyConfig blocks typing/delivered/seen endpoints accurately" {
    const cfg: PrivacyConfig = .{
        .block_typing = true,
        .block_delivered = false,
        .block_seen = true,
    };
    try std.testing.expect(cfg.isUrlBlocked("https://tt-chat.chat.zalo.me/api/message/typing"));
    try std.testing.expect(!cfg.isUrlBlocked("https://tt-chat.chat.zalo.me/api/message/delivered"));
    try std.testing.expect(cfg.isUrlBlocked("https://tt-chat.chat.zalo.me/api/e2ee/pc/t/message/seen"));
    try std.testing.expect(!cfg.isUrlBlocked("https://tt-chat.chat.zalo.me/api/message/sms"));
    try std.testing.expectEqual(@as(u8, 2), cfg.activeCount());
}

test "percentDecode handles valid escapes and raw base64 characters" {
    const alloc = std.testing.allocator;
    const decoded = try percentDecode(alloc, "abc%2Bdef%2F123%3D%ZZ+ok");
    defer alloc.free(decoded);
    try std.testing.expectEqualStrings("abc+def/123=%ZZ+ok", decoded);
}
