//! The health verdict engine. One pure implementation grades a drive, a single
//! SMART row and the reasons list, so the overview tag, the detail banner, the
//! table chips and the threshold PUT response can never disagree.
//!
//! Every rule matches on the SMART attribute ID, never on the attribute name,
//! so a vendor that renames Media_Wearout_Indicator still grades as ID 5.

const std = @import("std");
const models = @import("models.zig");
const smart = @import("smart.zig");
const timeutil = @import("timeutil.zig");

pub const Verdict = enum {
    passed,
    warning,
    failing,

    /// Lower rank sorts first: failing drives lead the overview.
    pub fn rank(self: Verdict) u8 {
        return switch (self) {
            .failing => 0,
            .warning => 1,
            .passed => 2,
        };
    }
};

pub const Reason = struct {
    code: []const u8,
    message: []const u8,
};

pub const Evaluation = struct {
    verdict: Verdict,
    reasons: []const Reason,
};

pub const hottest_limit_celsius: i32 = 55;
pub const temperature_window_seconds: i64 = 24 * 60 * 60;

/// Grades one row with the same rules that grade the whole drive.
pub fn rowVerdict(attribute: models.SmartAttribute) Verdict {
    if (attribute.attr_type == .@"pre-fail" and attribute.normalized_value <= attribute.threshold) return .failing;
    if (smart.isSectorRule(attribute.smart_id) and attribute.raw_value > 0) return .failing;
    if (attribute.attr_type == .@"old-age" and attribute.normalized_value <= attribute.threshold) return .warning;
    return .passed;
}

pub fn hottestInWindow(samples: []const models.TemperatureSample, now: i64, window_seconds: i64) ?i32 {
    var hottest: ?i32 = null;
    for (samples) |reading| {
        const recorded = timeutil.parseIso(reading.recorded_at) catch continue;
        if (recorded < now - window_seconds) continue;
        if (recorded > now + 120) continue;
        if (hottest == null or reading.celsius > hottest.?) hottest = reading.celsius;
    }
    return hottest;
}

pub fn evaluate(
    alloc: std.mem.Allocator,
    attributes: []const models.SmartAttribute,
    samples: []const models.TemperatureSample,
    now: i64,
) !Evaluation {
    var reasons: std.ArrayListUnmanaged(Reason) = .{};
    var failing = false;
    var warning = false;

    for (attributes) |attribute| {
        switch (rowVerdict(attribute)) {
            .failing => {
                failing = true;
                if (smart.isSectorRule(attribute.smart_id) and attribute.raw_value > 0) {
                    try reasons.append(alloc, .{
                        .code = "sector_raw",
                        .message = try std.fmt.allocPrint(alloc, "ID {d} {s}: {d} {s}(s) recorded — raw value is above zero", .{
                            attribute.smart_id, attribute.name, attribute.raw_value, smart.sectorRuleLabel(attribute.smart_id),
                        }),
                    });
                }
                if (attribute.attr_type == .@"pre-fail" and attribute.normalized_value <= attribute.threshold) {
                    try reasons.append(alloc, .{
                        .code = "threshold_prefail",
                        .message = try std.fmt.allocPrint(alloc, "ID {d} {s}: Pre-fail value {d} is at or below its threshold {d}", .{
                            attribute.smart_id, attribute.name, attribute.normalized_value, attribute.threshold,
                        }),
                    });
                }
            },
            .warning => {
                warning = true;
                try reasons.append(alloc, .{
                    .code = "threshold_oldage",
                    .message = try std.fmt.allocPrint(alloc, "ID {d} {s}: Old-age value {d} is at or below its threshold {d}", .{
                        attribute.smart_id, attribute.name, attribute.normalized_value, attribute.threshold,
                    }),
                });
            },
            .passed => {},
        }
    }

    if (hottestInWindow(samples, now, temperature_window_seconds)) |hottest| {
        if (hottest > hottest_limit_celsius) {
            warning = true;
            try reasons.append(alloc, .{
                .code = "temperature",
                .message = try std.fmt.allocPrint(alloc, "Hottest sample in the last 24 h is {d} °C, above the {d} °C limit", .{
                    hottest, hottest_limit_celsius,
                }),
            });
        }
    }

    const verdict: Verdict = if (failing) .failing else if (warning) .warning else .passed;
    return .{ .verdict = verdict, .reasons = try reasons.toOwnedSlice(alloc) };
}

fn attr(smart_id: u32, name: []const u8, attr_type: models.AttrType, value: u8, threshold: u8, raw: i64) models.SmartAttribute {
    return .{
        .id = "a",
        .drive_id = "d",
        .smart_id = smart_id,
        .name = name,
        .attr_type = attr_type,
        .normalized_value = value,
        .worst = value,
        .threshold = threshold,
        .raw_value = raw,
        .updated_at = "2026-05-17T00:00:00Z",
    };
}

fn sample(alloc: std.mem.Allocator, seconds_ago: i64, celsius: i32) !models.TemperatureSample {
    const now = timeutil.now();
    return .{
        .id = "s",
        .drive_id = "d",
        .recorded_at = try timeutil.isoAlloc(alloc, now - seconds_ago),
        .celsius = celsius,
    };
}

test "pre-fail attribute at threshold fails the drive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(197, "Current_Pending_Sector", .@"pre-fail", 0, 0, 0),
        attr(9, "Power_On_Hours", .@"old-age", 98, 0, 41230),
    };
    const result = try evaluate(a, &attributes, &.{}, timeutil.now());
    try std.testing.expectEqual(Verdict.failing, result.verdict);
    try std.testing.expect(result.reasons.len >= 1);
    try std.testing.expect(std.mem.indexOf(u8, result.reasons[0].message, "197") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.reasons[0].message, "Current_Pending_Sector") != null);
}

test "pending sector raw value above zero fails the drive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(197, "Current_Pending_Sector", .@"pre-fail", 100, 0, 8),
    };
    const result = try evaluate(a, &attributes, &.{}, timeutil.now());
    try std.testing.expectEqual(Verdict.failing, result.verdict);
    try std.testing.expectEqualStrings("sector_raw", result.reasons[0].code);
}

test "rules match on SMART id even when the attribute is renamed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(5, "Media_Wearout", .@"pre-fail", 100, 0, 3),
    };
    const result = try evaluate(a, &attributes, &.{}, timeutil.now());
    try std.testing.expectEqual(Verdict.failing, result.verdict);
    try std.testing.expect(std.mem.indexOf(u8, result.reasons[0].message, "Media_Wearout") != null);
}

test "old-age attribute at threshold warns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(190, "Airflow_Temperature_Cel", .@"old-age", 38, 40, 38),
    };
    const result = try evaluate(a, &attributes, &.{}, timeutil.now());
    try std.testing.expectEqual(Verdict.warning, result.verdict);
    try std.testing.expectEqualStrings("threshold_oldage", result.reasons[0].code);
}

test "hot sample in the last 24h warns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(1, "Raw_Read_Error_Rate", .@"pre-fail", 100, 51, 0),
    };
    const samples = [_]models.TemperatureSample{
        try sample(a, 3 * 3600, 44),
        try sample(a, 2 * 3600, 57),
    };
    const result = try evaluate(a, &attributes, &samples, timeutil.now());
    try std.testing.expectEqual(Verdict.warning, result.verdict);
    try std.testing.expectEqualStrings("temperature", result.reasons[0].code);
}

test "old hot sample outside the 24h window is ignored" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const samples = [_]models.TemperatureSample{
        try sample(a, 30 * 3600, 61),
        try sample(a, 2 * 3600, 38),
    };
    const result = try evaluate(a, &.{}, &samples, timeutil.now());
    try std.testing.expectEqual(Verdict.passed, result.verdict);
}

test "clean drive passes with no reasons" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const attributes = [_]models.SmartAttribute{
        attr(1, "Raw_Read_Error_Rate", .@"pre-fail", 100, 51, 0),
        attr(5, "Reallocated_Sector_Ct", .@"pre-fail", 100, 0, 0),
        attr(190, "Airflow_Temperature_Cel", .@"old-age", 62, 40, 34),
    };
    const samples = [_]models.TemperatureSample{
        try sample(a, 3600, 34),
    };
    const result = try evaluate(a, &attributes, &samples, timeutil.now());
    try std.testing.expectEqual(Verdict.passed, result.verdict);
    try std.testing.expectEqual(@as(usize, 0), result.reasons.len);
}

test "failing outranks warning" {
    try std.testing.expect(Verdict.failing.rank() < Verdict.warning.rank());
    try std.testing.expect(Verdict.warning.rank() < Verdict.passed.rank());
}
