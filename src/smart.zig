//! SMART attribute knowledge: the standard 9-attribute template a drive is
//! created with, display names, and the sector rules that grade a drive.

const std = @import("std");
const models = @import("models.zig");

pub const Template = struct {
    smart_id: u32,
    name: []const u8,
    attr_type: models.AttrType,
    value: u8,
    worst: u8,
    threshold: u8,
};

/// The nine attributes Diskwatch creates for a new drive (and the shape of the
/// SMART data a smartctl agent would push through /api/ingest/smart).
pub const standard_template = [_]Template{
    .{ .smart_id = 1, .name = "Raw_Read_Error_Rate", .attr_type = .@"pre-fail", .value = 100, .worst = 100, .threshold = 51 },
    .{ .smart_id = 5, .name = "Reallocated_Sector_Ct", .attr_type = .@"pre-fail", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 9, .name = "Power_On_Hours", .attr_type = .@"old-age", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 12, .name = "Power_Cycle_Count", .attr_type = .@"old-age", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 187, .name = "Reported_Uncorrect", .attr_type = .@"old-age", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 190, .name = "Airflow_Temperature_Cel", .attr_type = .@"old-age", .value = 62, .worst = 45, .threshold = 40 },
    .{ .smart_id = 197, .name = "Current_Pending_Sector", .attr_type = .@"pre-fail", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 198, .name = "Offline_Uncorrectable", .attr_type = .@"pre-fail", .value = 100, .worst = 100, .threshold = 0 },
    .{ .smart_id = 199, .name = "UDMA_CRC_Error_Count", .attr_type = .@"old-age", .value = 200, .worst = 200, .threshold = 0 },
};

/// Attributes whose raw value above zero means the platter is already losing data.
pub const sector_rule_ids = [_]u32{ 5, 197, 198 };

pub fn isSectorRule(smart_id: u32) bool {
    inline for (sector_rule_ids) |id| {
        if (smart_id == id) return true;
    }
    return false;
}

pub fn templateName(smart_id: u32) []const u8 {
    inline for (standard_template) |t| {
        if (t.smart_id == smart_id) return t.name;
    }
    return "Unknown_Attribute";
}

pub fn templateType(smart_id: u32) models.AttrType {
    inline for (standard_template) |t| {
        if (t.smart_id == smart_id) return t.attr_type;
    }
    return .@"old-age";
}

/// How the rule names the attribute in a human-readable reason.
pub fn sectorRuleLabel(smart_id: u32) []const u8 {
    return switch (smart_id) {
        5 => "reallocated sector",
        197 => "current pending sector",
        198 => "offline uncorrectable sector",
        else => "sector",
    };
}

test "template covers the nine standard ids" {
    const expected = [_]u32{ 1, 5, 9, 12, 187, 190, 197, 198, 199 };
    try std.testing.expectEqual(expected.len, standard_template.len);
    for (expected) |id| {
        var found = false;
        for (standard_template) |t| {
            if (t.smart_id == id) found = true;
        }
        try std.testing.expect(found);
    }
}

test "sector rule ids" {
    try std.testing.expect(isSectorRule(5));
    try std.testing.expect(isSectorRule(197));
    try std.testing.expect(isSectorRule(198));
    try std.testing.expect(!isSectorRule(190));
}
