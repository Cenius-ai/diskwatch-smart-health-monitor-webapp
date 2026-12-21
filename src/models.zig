//! Persisted entity shapes. Every string is owned by the store arena.

const std = @import("std");

pub const AttrType = enum {
    @"pre-fail",
    @"old-age",

    pub fn label(self: AttrType) []const u8 {
        return switch (self) {
            .@"pre-fail" => "Pre-fail",
            .@"old-age" => "Old-age",
        };
    }
};

pub const User = struct {
    id: []const u8,
    email: []const u8,
    username: []const u8,
    password_hash: []const u8,
    password_salt: []const u8,
    iterations: u32 = 20000,
    created_at: []const u8,
};

pub const Drive = struct {
    id: []const u8,
    label: []const u8,
    model: []const u8,
    serial: []const u8,
    device_path: []const u8,
    capacity_bytes: u64,
    created_at: []const u8,
    updated_at: []const u8,
};

pub const SmartAttribute = struct {
    id: []const u8,
    drive_id: []const u8,
    smart_id: u32,
    name: []const u8,
    attr_type: AttrType,
    normalized_value: u8,
    worst: u8,
    threshold: u8,
    raw_value: i64,
    updated_at: []const u8,
};

pub const TemperatureSample = struct {
    id: []const u8,
    drive_id: []const u8,
    recorded_at: []const u8,
    celsius: i32,
};

test "attribute type labels" {
    try std.testing.expectEqualStrings("Pre-fail", AttrType.@"pre-fail".label());
    try std.testing.expectEqualStrings("Old-age", AttrType.@"old-age".label());
}
