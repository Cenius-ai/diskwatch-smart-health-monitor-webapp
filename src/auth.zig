//! Password hashing (salted, iterated SHA-256) and HMAC-signed session tokens.
//!
//! The MVP deliberately avoids argon2/scrypt because it has no C dependencies;
//! the iteration count slows a brute-force attempt and the README names the
//! upgrade path. Password comparison and MAC comparison are constant time.

const std = @import("std");

pub const iterations: u32 = 20000;
pub const session_cookie = "dw_session";
pub const session_ttl_seconds: i64 = 7 * 24 * 60 * 60;

pub fn hexEncode(alloc: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const out = try alloc.alloc(u8, bytes.len * 2);
    const table = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[i * 2] = table[b >> 4];
        out[i * 2 + 1] = table[b & 0x0f];
    }
    return out;
}

pub fn randomHex(alloc: std.mem.Allocator, byte_len: usize) ![]const u8 {
    const raw = try alloc.alloc(u8, byte_len);
    defer alloc.free(raw);
    std.crypto.random.bytes(raw);
    return hexEncode(alloc, raw);
}

pub fn passwordDigest(password: []const u8, salt_hex: []const u8, iters: u32) [32]u8 {
    const Sha256 = std.crypto.hash.sha2.Sha256;
    var digest: [32]u8 = undefined;

    var initial = Sha256.init(.{});
    initial.update(salt_hex);
    initial.update(":");
    initial.update(password);
    initial.final(&digest);

    var round: u32 = 0;
    while (round < iters) : (round += 1) {
        var h = Sha256.init(.{});
        h.update(&digest);
        h.update(salt_hex);
        h.final(&digest);
    }
    return digest;
}

/// Returns the hex-encoded hash plus the salt used, both arena-owned.
pub fn hashPassword(alloc: std.mem.Allocator, password: []const u8, salt_hex: []const u8) !struct { hash: []const u8, salt: []const u8 } {
    const digest = passwordDigest(password, salt_hex, iterations);
    return .{ .hash = try hexEncode(alloc, &digest), .salt = salt_hex };
}

pub fn verifyPassword(stored_hash_hex: []const u8, salt_hex: []const u8, iters: u32, password: []const u8) bool {
    if (stored_hash_hex.len != 64 or salt_hex.len == 0) return false;
    var expected: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&expected, stored_hash_hex) catch return false;
    const actual = passwordDigest(password, salt_hex, iters);
    return std.crypto.utils.timingSafeEql([32]u8, expected, actual);
}

pub const Session = struct {
    email: []const u8,
    expires_at: i64,
};

/// Token layout: hex("email|expires_at") "." hex(hmac_sha256(payload, secret)).
pub fn signSession(alloc: std.mem.Allocator, secret: []const u8, email: []const u8, expires_at: i64) ![]const u8 {
    const payload = try std.fmt.allocPrint(alloc, "{s}|{d}", .{ email, expires_at });
    defer alloc.free(payload);
    var mac: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&mac, payload, secret);
    const payload_hex = try hexEncode(alloc, payload);
    defer alloc.free(payload_hex);
    const mac_hex = try hexEncode(alloc, &mac);
    defer alloc.free(mac_hex);
    return std.fmt.allocPrint(alloc, "{s}.{s}", .{ payload_hex, mac_hex });
}

pub fn verifySession(alloc: std.mem.Allocator, secret: []const u8, token: []const u8, now: i64) !Session {
    const dot = std.mem.indexOfScalar(u8, token, '.') orelse return error.BadSession;
    const payload_hex = token[0..dot];
    const mac_hex = token[dot + 1 ..];
    if (payload_hex.len == 0 or payload_hex.len % 2 != 0 or mac_hex.len != 64) return error.BadSession;

    const payload = try alloc.alloc(u8, payload_hex.len / 2);
    defer alloc.free(payload);
    _ = std.fmt.hexToBytes(payload, payload_hex) catch return error.BadSession;

    var expected: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&expected, mac_hex) catch return error.BadSession;

    var actual: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&actual, payload, secret);
    if (!std.crypto.utils.timingSafeEql([32]u8, expected, actual)) return error.BadSession;

    const bar = std.mem.lastIndexOfScalar(u8, payload, '|') orelse return error.BadSession;
    const email = payload[0..bar];
    if (email.len == 0) return error.BadSession;
    const expires_at = std.fmt.parseInt(i64, payload[bar + 1 ..], 10) catch return error.BadSession;
    if (expires_at <= now) return error.SessionExpired;

    return .{ .email = try alloc.dupe(u8, email), .expires_at = expires_at };
}

/// Extracts one cookie value from a raw `Cookie:` header value.
pub fn cookieFromHeader(header: []const u8, name: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, header, ';');
    while (it.next()) |raw| {
        const pair = std.mem.trim(u8, raw, " \t");
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        const key = std.mem.trim(u8, pair[0..eq], " \t");
        if (std.mem.eql(u8, key, name)) return std.mem.trim(u8, pair[eq + 1 ..], " \t");
    }
    return null;
}

test "password hash verifies and rejects" {
    const alloc = std.testing.allocator;
    const salt = try randomHex(alloc, 16);
    defer alloc.free(salt);
    const hashed = try hashPassword(alloc, "cenius", salt);
    defer alloc.free(hashed.hash);

    try std.testing.expect(verifyPassword(hashed.hash, salt, iterations, "cenius"));
    try std.testing.expect(!verifyPassword(hashed.hash, salt, iterations, "ceniuS"));
    try std.testing.expect(!verifyPassword(hashed.hash, salt, iterations, ""));
    try std.testing.expect(!verifyPassword("not-hex", salt, iterations, "cenius"));
}

test "password hash is salted" {
    const alloc = std.testing.allocator;
    const salt_a = try randomHex(alloc, 16);
    defer alloc.free(salt_a);
    const salt_b = try randomHex(alloc, 16);
    defer alloc.free(salt_b);
    try std.testing.expect(!std.mem.eql(u8, salt_a, salt_b));

    const a = try hashPassword(alloc, "cenius", salt_a);
    defer alloc.free(a.hash);
    const b = try hashPassword(alloc, "cenius", salt_b);
    defer alloc.free(b.hash);
    try std.testing.expect(!std.mem.eql(u8, a.hash, b.hash));
}

test "session sign and verify" {
    const alloc = std.testing.allocator;
    const token = try signSession(alloc, "super-secret", "cenius@cenius.ai", 2000);
    defer alloc.free(token);

    const session = try verifySession(alloc, "super-secret", token, 1000);
    defer alloc.free(session.email);
    try std.testing.expectEqualStrings("cenius@cenius.ai", session.email);
    try std.testing.expectEqual(@as(i64, 2000), session.expires_at);

    try std.testing.expectError(error.SessionExpired, verifySession(alloc, "super-secret", token, 2000));
    try std.testing.expectError(error.BadSession, verifySession(alloc, "other-secret", token, 1000));
}

test "tampered session payload is rejected" {
    const alloc = std.testing.allocator;
    const token = try signSession(alloc, "super-secret", "cenius@cenius.ai", 2000);
    defer alloc.free(token);

    var copy = try alloc.dupe(u8, token);
    defer alloc.free(copy);
    copy[0] = if (copy[0] == 'a') 'b' else 'a';
    try std.testing.expectError(error.BadSession, verifySession(alloc, "super-secret", copy, 1000));
}

test "cookie extraction" {
    const header = "theme=dark; dw_session=abc.def; other=1";
    try std.testing.expectEqualStrings("abc.def", cookieFromHeader(header, "dw_session").?);
    try std.testing.expect(cookieFromHeader(header, "missing") == null);
}
