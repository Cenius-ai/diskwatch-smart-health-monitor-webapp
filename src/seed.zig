//! Idempotent demo seed: the two admin accounts, four drives covering
//! passed / warning / failing, the nine SMART attributes each, and 14 days of
//! hourly temperature history ending at seed time.

const std = @import("std");
const models = @import("models.zig");
const smart = @import("smart.zig");
const store_mod = @import("store.zig");
const timeutil = @import("timeutil.zig");

const day_seconds: i64 = 24 * 60 * 60;
const history_days: i64 = 14;

pub const demo_accounts = [_]struct { email: []const u8, username: []const u8, password: []const u8 }{
    .{ .email = "cenius@cenius.ai", .username = "cenius", .password = "cenius" },
    .{ .email = "admin@diskwatch.local", .username = "admin", .password = "diskwatch" },
};

const AttrSeed = struct {
    value: u8,
    worst: u8,
    threshold: u8,
    raw: i64,
};

const DriveSeed = struct {
    label: []const u8,
    model: []const u8,
    serial: []const u8,
    device_path: []const u8,
    capacity_bytes: u64,
    base_temp: f64,
    swing: f64,
    hot_recent: ?i32 = null,
    attributes: [9]AttrSeed,
};

const healthy: [9]AttrSeed = .{
    .{ .value = 100, .worst = 100, .threshold = 51, .raw = 0 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 15_320 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 96 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
    .{ .value = 62, .worst = 45, .threshold = 40, .raw = 34 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
    .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
    .{ .value = 200, .worst = 200, .threshold = 0, .raw = 0 },
};

pub const seeded_drives = [_]DriveSeed{
    // Failing: eight current pending sectors on ID 197.
    .{
        .label = "Tank — Parity 2",
        .model = "WDC WD40EFRX-68N32N0",
        .serial = "WD-WCC7K4PN9L2T",
        .device_path = "/dev/sdb",
        .capacity_bytes = 4_000_787_030_016,
        .base_temp = 46.0,
        .swing = 3.0,
        .attributes = .{
            .{ .value = 100, .worst = 99, .threshold = 51, .raw = 0 },
            .{ .value = 99, .worst = 99, .threshold = 0, .raw = 0 },
            .{ .value = 89, .worst = 89, .threshold = 0, .raw = 41_230 },
            .{ .value = 97, .worst = 97, .threshold = 0, .raw = 821 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 48, .worst = 41, .threshold = 40, .raw = 48 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 8 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 200, .worst = 200, .threshold = 0, .raw = 3 },
        },
    },
    // Warning: the last hours of samples run hot (> 55 °C).
    .{
        .label = "Media vault",
        .model = "Samsung SSD 870 EVO 2TB",
        .serial = "S6PNNJ0T512345",
        .device_path = "/dev/sda",
        .capacity_bytes = 2_000_398_934_016,
        .base_temp = 41.0,
        .swing = 2.5,
        .hot_recent = 57,
        .attributes = .{
            .{ .value = 100, .worst = 100, .threshold = 51, .raw = 0 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 98, .worst = 98, .threshold = 0, .raw = 6_142 },
            .{ .value = 99, .worst = 99, .threshold = 0, .raw = 214 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 60, .worst = 45, .threshold = 40, .raw = 40 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 200, .worst = 200, .threshold = 0, .raw = 0 },
        },
    },
    // Warning: Airflow_Temperature_Cel (ID 190) has fallen to its threshold.
    .{
        .label = "Scratch NVMe",
        .model = "Crucial P3 Plus 1TB",
        .serial = "2218E5C93F2A",
        .device_path = "/dev/nvme0n1",
        .capacity_bytes = 1_000_204_886_016,
        .base_temp = 38.0,
        .swing = 2.0,
        .attributes = .{
            .{ .value = 100, .worst = 100, .threshold = 51, .raw = 0 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 96, .worst = 96, .threshold = 0, .raw = 9_874 },
            .{ .value = 98, .worst = 98, .threshold = 0, .raw = 412 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 38, .worst = 30, .threshold = 40, .raw = 38 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 100, .worst = 100, .threshold = 0, .raw = 0 },
            .{ .value = 200, .worst = 200, .threshold = 0, .raw = 0 },
        },
    },
    // Passed: cold backup drive with a clean SMART table.
    .{
        .label = "Cold backup",
        .model = "Seagate ST8000VN004",
        .serial = "ZL2H9K7Q",
        .device_path = "/dev/sdc",
        .capacity_bytes = 8_001_563_222_016,
        .base_temp = 33.0,
        .swing = 1.8,
        .attributes = healthy,
    },
};

pub fn ensureSeed(store: *store_mod.Store) !void {
    store.mutex.lock();
    defer store.mutex.unlock();

    for (demo_accounts) |account| {
        if (!store.hasUserEmail(account.email)) {
            try store.addUser(account.email, account.username, account.password);
        }
    }

    for (seeded_drives) |seed| {
        if (store.driveBySerial(seed.serial) != null) continue;
        try seedDrive(store, seed);
    }
    try store.save();
}

fn seedDrive(store: *store_mod.Store, seed: DriveSeed) !void {
    const a = store.arena.allocator();
    const now = timeutil.now();
    const now_iso = try timeutil.isoAlloc(a, now);

    try store.drives.append(a, .{
        .id = try auth_random_id(store),
        .label = try a.dupe(u8, seed.label),
        .model = try a.dupe(u8, seed.model),
        .serial = try a.dupe(u8, seed.serial),
        .device_path = try a.dupe(u8, seed.device_path),
        .capacity_bytes = seed.capacity_bytes,
        .created_at = now_iso,
        .updated_at = now_iso,
    });
    const drive = &store.drives.items[store.drives.items.len - 1];

    for (smart.standard_template, 0..) |template, index| {
        const values = seed.attributes[index];
        try store.attributes.append(a, .{
            .id = try auth_random_id(store),
            .drive_id = drive.id,
            .smart_id = template.smart_id,
            .name = try a.dupe(u8, template.name),
            .attr_type = template.attr_type,
            .normalized_value = values.value,
            .worst = values.worst,
            .threshold = values.threshold,
            .raw_value = values.raw,
            .updated_at = now_iso,
        });
    }

    const total_samples = history_days * 24;
    var offset: i64 = total_samples;
    while (offset >= 0) : (offset -= 1) {
        const epoch = now - offset * 3600;
        var celsius: i32 = undefined;
        if (seed.hot_recent) |hot| {
            celsius = if (offset <= 6) hot - @as(i32, @intCast(@mod(offset, 2))) else pseudoTemp(seed.serial, epoch, seed.base_temp, seed.swing);
        } else {
            celsius = pseudoTemp(seed.serial, epoch, seed.base_temp, seed.swing);
        }
        try store.samples.append(a, .{
            .id = try auth_random_id(store),
            .drive_id = drive.id,
            .recorded_at = try timeutil.isoAlloc(a, epoch),
            .celsius = celsius,
        });
    }
}

fn auth_random_id(store: *store_mod.Store) ![]const u8 {
    return @import("auth.zig").randomHex(store.arena.allocator(), 8);
}

/// Deterministic per (serial, hour) temperature: a diurnal curve plus a stable
/// jitter derived from the hash, so the chart looks real but never changes
/// between runs seeded at the same hour.
fn pseudoTemp(serial: []const u8, epoch: i64, base: f64, swing: f64) i32 {
    const hour_of_day = @divFloor(@mod(epoch, day_seconds), 3600);
    const diurnal = swing * std.math.sin((@as(f64, @floatFromInt(hour_of_day)) - 9.0) / 24.0 * 2.0 * std.math.pi);

    var hasher = std.hash.Wyhash.init(0x9e3779b97f4a7c15);
    hasher.update(serial);
    var buf: [8]u8 = undefined;
    std.mem.writeInt(i64, &buf, epoch, .little);
    hasher.update(&buf);
    const noise = @as(f64, @floatFromInt(hasher.final() % 1000)) / 1000.0;

    const value = base + diurnal + (noise - 0.5) * 3.0;
    return @intFromFloat(@round(value));
}

test "seed is idempotent and covers every verdict" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    const store = try store_mod.Store.open(std.testing.allocator, path);
    defer store.deinit();

    try ensureSeed(store);
    const drive_count = store.driveCount();
    try std.testing.expectEqual(@as(usize, 4), drive_count);
    const user_count = store.users.items.len;
    try std.testing.expectEqual(@as(usize, 2), user_count);

    // Second run must not duplicate anything.
    try ensureSeed(store);
    try std.testing.expectEqual(drive_count, store.driveCount());
    try std.testing.expectEqual(user_count, store.users.items.len);

    // Every drive has the nine attribute IDs and 14 days of hourly samples.
    const verdict_mod = @import("verdict.zig");
    var seen = [_]bool{ false, false, false };
    for (store.drives.items) |drive| {
        const attrs = try store.attrsFor(std.testing.allocator, drive.id);
        defer std.testing.allocator.free(attrs);
        try std.testing.expectEqual(@as(usize, 9), attrs.len);
        try std.testing.expectEqual(@as(u32, 197), attrs[6].smart_id);
        try std.testing.expectEqual(models.AttrType.@"pre-fail", attrs[6].attr_type);

        const samples = try store.samplesFor(std.testing.allocator, drive.id);
        defer std.testing.allocator.free(samples);
        try std.testing.expectEqual(@as(usize, 14 * 24 + 1), samples.len);

        var reason_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer reason_arena.deinit();
        const evaluation = try verdict_mod.evaluate(reason_arena.allocator(), attrs, samples, timeutil.now());
        switch (evaluation.verdict) {
            .passed => seen[0] = true,
            .warning => seen[1] = true,
            .failing => seen[2] = true,
        }
    }
    try std.testing.expect(seen[0] and seen[1] and seen[2]);
}

test "demo credential verifies through the real auth path" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    const store = try store_mod.Store.open(std.testing.allocator, path);
    defer store.deinit();
    try ensureSeed(store);

    const user = store.findUserByLogin("cenius@cenius.ai") orelse return error.MissingUser;
    try std.testing.expect(@import("auth.zig").verifyPassword(user.password_hash, user.password_salt, user.iterations, "cenius"));
    try std.testing.expect(!@import("auth.zig").verifyPassword(user.password_hash, user.password_salt, user.iterations, "wrong"));

    const by_username = store.findUserByLogin("cenius") orelse return error.MissingUser;
    try std.testing.expectEqualStrings(user.email, by_username.email);
}
