//! Single-document JSON store with atomic writes.
//!
//! The whole database lives in memory as arena-owned slices and is flushed to
//! data/db.json with write-temp-then-rename, so a crash can never leave a
//! truncated file behind. Callers hold `mutex` for the duration of a request.

const std = @import("std");
const models = @import("models.zig");
const timeutil = @import("timeutil.zig");
const auth = @import("auth.zig");
const smart = @import("smart.zig");

pub const Store = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    path: []const u8,
    tmp_path: []const u8,
    mutex: std.Thread.Mutex = .{},

    schema_version: u32 = 1,
    session_secret: []const u8 = "",
    signing_secret: []const u8 = "",
    created_at: []const u8 = "",

    users: std.ArrayListUnmanaged(models.User) = .{},
    drives: std.ArrayListUnmanaged(models.Drive) = .{},
    attributes: std.ArrayListUnmanaged(models.SmartAttribute) = .{},
    samples: std.ArrayListUnmanaged(models.TemperatureSample) = .{},

    const DbFile = struct {
        schema_version: u32 = 1,
        session_secret: []const u8 = "",
        created_at: []const u8 = "",
        users: []const models.User = &.{},
        drives: []const models.Drive = &.{},
        attributes: []const models.SmartAttribute = &.{},
        samples: []const models.TemperatureSample = &.{},
    };

    pub fn open(gpa: std.mem.Allocator, path: []const u8) !*Store {
        const self = try gpa.create(Store);
        errdefer gpa.destroy(self);
        const owned_path = try gpa.dupe(u8, path);
        errdefer gpa.free(owned_path);
        const tmp_name = try std.fmt.allocPrint(gpa, "{s}.tmp", .{path});
        defer gpa.free(tmp_name);
        const owned_tmp = try gpa.dupe(u8, tmp_name);
        errdefer gpa.free(owned_tmp);

        self.* = .{
            .gpa = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .path = owned_path,
            .tmp_path = owned_tmp,
        };

        const loaded = try self.load();
        if (!loaded) {
            const a = self.arena.allocator();
            self.session_secret = try auth.randomHex(a, 32);
            self.signing_secret = self.session_secret;
            self.created_at = try timeutil.isoAlloc(a, timeutil.now());
            try self.save();
        }
        if (self.signing_secret.len == 0) self.signing_secret = self.session_secret;
        if (self.created_at.len == 0) self.created_at = try timeutil.isoAlloc(self.arena.allocator(), timeutil.now());
        return self;
    }

    pub fn deinit(self: *Store) void {
        const gpa = self.gpa;
        self.arena.deinit();
        gpa.free(self.path);
        gpa.free(self.tmp_path);
        gpa.destroy(self);
    }

    /// An environment secret overrides the persisted one for signing only; the
    /// stored value is never overwritten (see README).
    pub fn applySigningSecret(self: *Store, env_secret: ?[]const u8) !void {
        if (env_secret) |value| {
            const trimmed = std.mem.trim(u8, value, " \t\r\n");
            if (trimmed.len > 0) self.signing_secret = try self.arena.allocator().dupe(u8, trimmed);
        }
        if (self.signing_secret.len == 0) self.signing_secret = self.session_secret;
    }

    fn load(self: *Store) !bool {
        const file = std.fs.cwd().openFile(self.path, .{}) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => return err,
        };
        defer file.close();

        const text = try file.readToEndAlloc(self.gpa, 64 * 1024 * 1024);
        defer self.gpa.free(text);
        if (std.mem.trim(u8, text, " \t\r\n").len == 0) return false;

        const parsed = try std.json.parseFromSlice(DbFile, self.gpa, text, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        const a = self.arena.allocator();
        const db = parsed.value;

        self.schema_version = db.schema_version;
        self.session_secret = try a.dupe(u8, db.session_secret);
        self.created_at = try a.dupe(u8, db.created_at);
        for (db.users) |user| {
            try self.users.append(a, .{
                .id = try a.dupe(u8, user.id),
                .email = try a.dupe(u8, user.email),
                .username = try a.dupe(u8, user.username),
                .password_hash = try a.dupe(u8, user.password_hash),
                .password_salt = try a.dupe(u8, user.password_salt),
                .iterations = user.iterations,
                .created_at = try a.dupe(u8, user.created_at),
            });
        }
        for (db.drives) |drive| {
            try self.drives.append(a, .{
                .id = try a.dupe(u8, drive.id),
                .label = try a.dupe(u8, drive.label),
                .model = try a.dupe(u8, drive.model),
                .serial = try a.dupe(u8, drive.serial),
                .device_path = try a.dupe(u8, drive.device_path),
                .capacity_bytes = drive.capacity_bytes,
                .created_at = try a.dupe(u8, drive.created_at),
                .updated_at = try a.dupe(u8, drive.updated_at),
            });
        }
        for (db.attributes) |attribute| {
            try self.attributes.append(a, .{
                .id = try a.dupe(u8, attribute.id),
                .drive_id = try a.dupe(u8, attribute.drive_id),
                .smart_id = attribute.smart_id,
                .name = try a.dupe(u8, attribute.name),
                .attr_type = attribute.attr_type,
                .normalized_value = attribute.normalized_value,
                .worst = attribute.worst,
                .threshold = attribute.threshold,
                .raw_value = attribute.raw_value,
                .updated_at = try a.dupe(u8, attribute.updated_at),
            });
        }
        for (db.samples) |sample| {
            try self.samples.append(a, .{
                .id = try a.dupe(u8, sample.id),
                .drive_id = try a.dupe(u8, sample.drive_id),
                .recorded_at = try a.dupe(u8, sample.recorded_at),
                .celsius = sample.celsius,
            });
        }
        return true;
    }

    pub fn save(self: *Store) !void {
        if (std.fs.path.dirname(self.path)) |dir| {
            if (dir.len > 0) std.fs.cwd().makePath(dir) catch |err| switch (err) {
                error.PathAlreadyExists => {},
                else => return err,
            };
        }
        const file = try std.fs.cwd().createFile(self.tmp_path, .{ .truncate = true });
        defer file.close();

        var buffered = std.io.bufferedWriter(file.writer());
        const writer = buffered.writer();
        const snapshot = .{
            .schema_version = self.schema_version,
            .session_secret = self.session_secret,
            .created_at = self.created_at,
            .users = self.users.items,
            .drives = self.drives.items,
            .attributes = self.attributes.items,
            .samples = self.samples.items,
        };
        try std.json.stringify(snapshot, .{ .whitespace = .indent_2 }, writer);
        try writer.writeByte('\n');
        try buffered.flush();
        try file.sync();
        try std.fs.cwd().rename(self.tmp_path, self.path);
    }

    fn newId(self: *Store) ![]const u8 {
        return auth.randomHex(self.arena.allocator(), 8);
    }

    // ---------------------------------------------------------------- lookups

    pub fn findUserByLogin(self: *Store, login: []const u8) ?*models.User {
        const needle = std.mem.trim(u8, login, " \t");
        if (needle.len == 0) return null;
        for (self.users.items) |*user| {
            if (std.ascii.eqlIgnoreCase(user.email, needle)) return user;
            if (std.ascii.eqlIgnoreCase(user.username, needle)) return user;
        }
        return null;
    }

    pub fn driveById(self: *Store, id: []const u8) ?*models.Drive {
        for (self.drives.items) |*drive| {
            if (std.mem.eql(u8, drive.id, id)) return drive;
        }
        return null;
    }

    pub fn driveBySerial(self: *Store, serial: []const u8) ?*models.Drive {
        const needle = std.mem.trim(u8, serial, " \t");
        for (self.drives.items) |*drive| {
            if (std.ascii.eqlIgnoreCase(drive.serial, needle)) return drive;
        }
        return null;
    }

    pub fn attributeBySmartId(self: *Store, drive_id: []const u8, smart_id: u32) ?*models.SmartAttribute {
        for (self.attributes.items) |*attribute| {
            if (attribute.smart_id == smart_id and std.mem.eql(u8, attribute.drive_id, drive_id)) return attribute;
        }
        return null;
    }

    /// Attributes for one drive, ordered by SMART ID (the table order).
    pub fn attrsFor(self: *Store, alloc: std.mem.Allocator, drive_id: []const u8) ![]models.SmartAttribute {
        var list: std.ArrayListUnmanaged(models.SmartAttribute) = .{};
        for (self.attributes.items) |attribute| {
            if (std.mem.eql(u8, attribute.drive_id, drive_id)) try list.append(alloc, attribute);
        }
        std.mem.sort(models.SmartAttribute, list.items, {}, attributeLessThan);
        return try list.toOwnedSlice(alloc);
    }

    /// Temperature samples for one drive, oldest first.
    pub fn samplesFor(self: *Store, alloc: std.mem.Allocator, drive_id: []const u8) ![]models.TemperatureSample {
        var list: std.ArrayListUnmanaged(models.TemperatureSample) = .{};
        for (self.samples.items) |item| {
            if (std.mem.eql(u8, item.drive_id, drive_id)) try list.append(alloc, item);
        }
        std.mem.sort(models.TemperatureSample, list.items, {}, sampleLessThan);
        return try list.toOwnedSlice(alloc);
    }

    pub fn latestSample(self: *Store, drive_id: []const u8) ?models.TemperatureSample {
        var best: ?models.TemperatureSample = null;
        for (self.samples.items) |item| {
            if (!std.mem.eql(u8, item.drive_id, drive_id)) continue;
            if (best == null or std.mem.order(u8, item.recorded_at, best.?.recorded_at) == .gt) best = item;
        }
        return best;
    }

    pub fn driveCount(self: *Store) usize {
        return self.drives.items.len;
    }

    // -------------------------------------------------------------- mutations

    pub const NewDrive = struct {
        label: []const u8,
        model: []const u8,
        serial: []const u8,
        device_path: []const u8,
        capacity_bytes: u64,
        temperature: i32,
    };

    pub fn createDrive(self: *Store, input: NewDrive) !*models.Drive {
        const a = self.arena.allocator();
        const now_iso = try timeutil.isoAlloc(a, timeutil.now());
        try self.drives.append(a, .{
            .id = try self.newId(),
            .label = try a.dupe(u8, input.label),
            .model = try a.dupe(u8, input.model),
            .serial = try a.dupe(u8, input.serial),
            .device_path = try a.dupe(u8, input.device_path),
            .capacity_bytes = input.capacity_bytes,
            .created_at = now_iso,
            .updated_at = now_iso,
        });
        const drive = &self.drives.items[self.drives.items.len - 1];

        for (smart.standard_template) |template| {
            try self.attributes.append(a, .{
                .id = try self.newId(),
                .drive_id = drive.id,
                .smart_id = template.smart_id,
                .name = try a.dupe(u8, template.name),
                .attr_type = template.attr_type,
                .normalized_value = template.value,
                .worst = template.worst,
                .threshold = template.threshold,
                .raw_value = 0,
                .updated_at = now_iso,
            });
        }

        try self.samples.append(a, .{
            .id = try self.newId(),
            .drive_id = drive.id,
            .recorded_at = now_iso,
            .celsius = input.temperature,
        });

        try self.save();
        return drive;
    }

    pub fn updateDriveIdentity(
        self: *Store,
        drive: *models.Drive,
        label: []const u8,
        model: []const u8,
        serial: []const u8,
        device_path: []const u8,
    ) !void {
        const a = self.arena.allocator();
        drive.label = try a.dupe(u8, label);
        drive.model = try a.dupe(u8, model);
        drive.serial = try a.dupe(u8, serial);
        drive.device_path = try a.dupe(u8, device_path);
        drive.updated_at = try timeutil.isoAlloc(a, timeutil.now());
        try self.save();
    }

    /// Removes the drive and cascades to its attributes and temperature samples.
    pub fn deleteDrive(self: *Store, drive_id: []const u8) !bool {
        var found = false;
        var i: usize = 0;
        while (i < self.drives.items.len) {
            if (std.mem.eql(u8, self.drives.items[i].id, drive_id)) {
                _ = self.drives.orderedRemove(i);
                found = true;
            } else i += 1;
        }
        if (!found) return false;

        i = 0;
        while (i < self.attributes.items.len) {
            if (std.mem.eql(u8, self.attributes.items[i].drive_id, drive_id)) {
                _ = self.attributes.orderedRemove(i);
            } else i += 1;
        }
        i = 0;
        while (i < self.samples.items.len) {
            if (std.mem.eql(u8, self.samples.items[i].drive_id, drive_id)) {
                _ = self.samples.orderedRemove(i);
            } else i += 1;
        }
        try self.save();
        return true;
    }

    pub fn setAttributeThreshold(self: *Store, attribute: *models.SmartAttribute, threshold: u8) !void {
        attribute.threshold = threshold;
        attribute.updated_at = try timeutil.isoAlloc(self.arena.allocator(), timeutil.now());
        try self.save();
    }

    pub fn appendSample(self: *Store, drive_id: []const u8, celsius: i32, epoch: i64) !void {
        const a = self.arena.allocator();
        try self.samples.append(a, .{
            .id = try self.newId(),
            .drive_id = drive_id,
            .recorded_at = try timeutil.isoAlloc(a, epoch),
            .celsius = celsius,
        });
    }

    pub fn touchDrive(self: *Store, drive: *models.Drive) !void {
        drive.updated_at = try timeutil.isoAlloc(self.arena.allocator(), timeutil.now());
    }

    pub fn addUser(self: *Store, email: []const u8, username: []const u8, password: []const u8) !void {
        const a = self.arena.allocator();
        const salt = try auth.randomHex(a, 16);
        const hashed = try auth.hashPassword(a, password, salt);
        try self.users.append(a, .{
            .id = try self.newId(),
            .email = try a.dupe(u8, email),
            .username = try a.dupe(u8, username),
            .password_hash = hashed.hash,
            .password_salt = hashed.salt,
            .iterations = auth.iterations,
            .created_at = try timeutil.isoAlloc(a, timeutil.now()),
        });
    }

    pub fn hasUserEmail(self: *Store, email: []const u8) bool {
        for (self.users.items) |user| {
            if (std.ascii.eqlIgnoreCase(user.email, email)) return true;
        }
        return false;
    }
};

fn attributeLessThan(_: void, a: models.SmartAttribute, b: models.SmartAttribute) bool {
    return a.smart_id < b.smart_id;
}

fn sampleLessThan(_: void, a: models.TemperatureSample, b: models.TemperatureSample) bool {
    return std.mem.order(u8, a.recorded_at, b.recorded_at) == .lt;
}

// ------------------------------------------------------------------- tests

test "store creates a database file with a generated secret" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    const store = try Store.open(std.testing.allocator, path);
    defer store.deinit();

    try std.testing.expect(store.session_secret.len == 64);
    try std.testing.expectEqualStrings(store.session_secret, store.signing_secret);

    const file = try tmp.dir.openFile("data/db.json", .{});
    defer file.close();
    const text = try file.readToEndAlloc(std.testing.allocator, 1 << 20);
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "\"schema_version\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "\"session_secret\"") != null);
}

test "store reloads the persisted session secret" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    var secret_copy: [64]u8 = undefined;
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        @memcpy(secret_copy[0..], store.session_secret[0..64]);
    }
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        try std.testing.expectEqualStrings(&secret_copy, store.session_secret);
    }
}

test "env secret overrides signing without overwriting the stored secret" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    var stored_copy: [64]u8 = undefined;
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        @memcpy(stored_copy[0..], store.session_secret[0..64]);
        try store.applySigningSecret("env-secret-value");
        try std.testing.expectEqualStrings("env-secret-value", store.signing_secret);
        try std.testing.expectEqualStrings(&stored_copy, store.session_secret);
    }
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        try std.testing.expectEqualStrings(&stored_copy, store.session_secret);
    }
}

test "drives persist across a restart with attributes and samples" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    var created_id: [32]u8 = undefined;
    var created_id_len: usize = 0;
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        const drive = try store.createDrive(.{
            .label = "Bay 1",
            .model = "WD40EFRX",
            .serial = "SN-1",
            .device_path = "/dev/sda",
            .capacity_bytes = 4_000_787_030_016,
            .temperature = 41,
        });
        @memcpy(created_id[0..drive.id.len], drive.id);
        created_id_len = drive.id.len;
        const attrs = try store.attrsFor(std.testing.allocator, drive.id);
        defer std.testing.allocator.free(attrs);
        try std.testing.expectEqual(@as(usize, 9), attrs.len);
    }
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        const drive = store.driveById(created_id[0..created_id_len]) orelse return error.MissingDrive;
        try std.testing.expectEqualStrings("Bay 1", drive.label);
        const attrs = try store.attrsFor(std.testing.allocator, drive.id);
        defer std.testing.allocator.free(attrs);
        try std.testing.expectEqual(@as(usize, 9), attrs.len);
        try std.testing.expectEqual(@as(u32, 1), attrs[0].smart_id);
        try std.testing.expectEqual(@as(u32, 199), attrs[8].smart_id);
        const samples = try store.samplesFor(std.testing.allocator, drive.id);
        defer std.testing.allocator.free(samples);
        try std.testing.expectEqual(@as(usize, 1), samples.len);
        try std.testing.expectEqual(@as(i32, 41), samples[0].celsius);
    }
}

test "deleting a drive cascades to attributes and samples" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    const store = try Store.open(std.testing.allocator, path);
    defer store.deinit();

    const drive = try store.createDrive(.{
        .label = "Bay 2",
        .model = "ST8000",
        .serial = "SN-2",
        .device_path = "/dev/sdb",
        .capacity_bytes = 8_001_563_222_016,
        .temperature = 38,
    });
    const id = try store.arena.allocator().dupe(u8, drive.id);
    try std.testing.expect(try store.deleteDrive(id));
    try std.testing.expect(store.driveById(id) == null);
    try std.testing.expectEqual(@as(usize, 0), store.attributes.items.len);
    try std.testing.expectEqual(@as(usize, 0), store.samples.items.len);
    try std.testing.expect(!(try store.deleteDrive(id)));
}

test "threshold mutation persists" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer std.testing.allocator.free(path);

    var drive_id: [32]u8 = undefined;
    var drive_id_len: usize = 0;
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        const drive = try store.createDrive(.{
            .label = "Bay 3",
            .model = "HUH7210",
            .serial = "SN-3",
            .device_path = "/dev/sdc",
            .capacity_bytes = 10_000_000_000_000,
            .temperature = 35,
        });
        @memcpy(drive_id[0..drive.id.len], drive.id);
        drive_id_len = drive.id.len;
        const attribute = store.attributeBySmartId(drive.id, 190).?;
        try store.setAttributeThreshold(attribute, 45);
    }
    {
        const store = try Store.open(std.testing.allocator, path);
        defer store.deinit();
        const attribute = store.attributeBySmartId(drive_id[0..drive_id_len], 190).?;
        try std.testing.expectEqual(@as(u8, 45), attribute.threshold);
    }
}
