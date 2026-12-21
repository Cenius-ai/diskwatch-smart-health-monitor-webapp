//! Minimal UTC ISO-8601 helpers. Timestamps are stored as "YYYY-MM-DDTHH:MM:SSZ"
//! so they sort lexicographically and stay readable in data/db.json.

const std = @import("std");

pub const iso_len = 20;

pub fn now() i64 {
    return std.time.timestamp();
}

pub fn isoAlloc(alloc: std.mem.Allocator, epoch: i64) ![]const u8 {
    const buf = try alloc.alloc(u8, iso_len);
    return formatIso(buf, epoch);
}

pub fn formatIso(buf: []u8, epoch: i64) []const u8 {
    std.debug.assert(buf.len >= iso_len);
    const clamped: i64 = if (epoch < 0) 0 else epoch;
    const total: u64 = @intCast(clamped);
    const days: i64 = @intCast(total / 86400);
    const rem: u64 = total % 86400;
    const c = civilFromDays(days);
    _ = std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        @as(u32, @intCast(c.year)), c.month, c.day,
        @as(u32, @intCast(rem / 3600)), @as(u32, @intCast((rem % 3600) / 60)), @as(u32, @intCast(rem % 60)),
    }) catch unreachable;
    return buf[0..iso_len];
}

pub fn parseIso(s: []const u8) !i64 {
    if (s.len < 19) return error.InvalidTimestamp;
    if (s[4] != '-' or s[7] != '-' or s[13] != ':' or s[16] != ':') return error.InvalidTimestamp;
    if (s[10] != 'T' and s[10] != ' ') return error.InvalidTimestamp;
    const year = std.fmt.parseInt(i64, s[0..4], 10) catch return error.InvalidTimestamp;
    const month = std.fmt.parseInt(u32, s[5..7], 10) catch return error.InvalidTimestamp;
    const day = std.fmt.parseInt(u32, s[8..10], 10) catch return error.InvalidTimestamp;
    const hour = std.fmt.parseInt(u32, s[11..13], 10) catch return error.InvalidTimestamp;
    const minute = std.fmt.parseInt(u32, s[14..16], 10) catch return error.InvalidTimestamp;
    const second = std.fmt.parseInt(u32, s[17..19], 10) catch return error.InvalidTimestamp;
    if (month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 60)
        return error.InvalidTimestamp;
    return daysFromCivil(year, month, day) * 86400 +
        @as(i64, hour) * 3600 + @as(i64, minute) * 60 + @as(i64, second);
}

const Civil = struct { year: i64, month: u32, day: u32 };

/// Howard Hinnant's days-from-civil inverse (proleptic Gregorian, UTC).
fn civilFromDays(days: i64) Civil {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe: u64 = @intCast(z - era * 146097);
    const yoe: u64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    const y: i64 = @as(i64, @intCast(yoe)) + era * 400;
    const doy: u64 = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const mp: u64 = (5 * doy + 2) / 153;
    const d: u64 = doy - (153 * mp + 2) / 5 + 1;
    const m: u64 = if (mp < 10) mp + 3 else mp - 9;
    return .{
        .year = if (m <= 2) y + 1 else y,
        .month = @intCast(m),
        .day = @intCast(d),
    };
}

fn daysFromCivil(year: i64, month: u32, day: u32) i64 {
    const y: i64 = if (month <= 2) year - 1 else year;
    const era = @divFloor(y, 400);
    const yoe: i64 = y - era * 400;
    const m: i64 = @intCast(month);
    const d: i64 = @intCast(day);
    const doy: i64 = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + d - 1;
    const doe: i64 = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

test "iso round trip" {
    const epoch: i64 = 1_700_000_000;
    var buf: [iso_len]u8 = undefined;
    const s = formatIso(&buf, epoch);
    try std.testing.expectEqualStrings("2023-11-14T22:13:20Z", s);
    try std.testing.expectEqual(epoch, try parseIso(s));
}

test "iso parses seeded style timestamps" {
    const s = "2026-05-17T09:04:05Z";
    try std.testing.expectEqual(@as(i64, 1779008645), try parseIso(s));
    try std.testing.expectError(error.InvalidTimestamp, parseIso("not-a-timestamp"));
}
