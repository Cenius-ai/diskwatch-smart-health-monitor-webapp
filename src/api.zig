//! JSON API. Every route except POST /api/login requires a valid session and
//! answers 401 {"error":"unauthenticated"} without an HTML body.

const std = @import("std");
const ctxmod = @import("ctx.zig");
const models = @import("models.zig");
const auth = @import("auth.zig");
const verdict_mod = @import("verdict.zig");
const timeutil = @import("timeutil.zig");

const Ctx = ctxmod.Ctx;

const ErrorBody = struct { @"error": []const u8 };
const FieldError = struct { name: []const u8, message: []const u8 };

const SampleOut = struct { recorded_at: []const u8, celsius: i32 };
const ReasonOut = struct { code: []const u8, message: []const u8 };

const DriveSummary = struct {
    id: []const u8,
    label: []const u8,
    model: []const u8,
    serial: []const u8,
    device_path: []const u8,
    capacity_bytes: u64,
    created_at: []const u8,
    updated_at: []const u8,
    verdict: verdict_mod.Verdict,
    reasons: []const ReasonOut,
    latest_sample: ?SampleOut,
    hottest_24h: ?i32,
    attribute_count: usize,
};

const AttributeOut = struct {
    id: []const u8,
    smart_id: u32,
    name: []const u8,
    attr_type: []const u8,
    normalized_value: u8,
    worst: u8,
    threshold: u8,
    raw_value: i64,
    row_verdict: verdict_mod.Verdict,
    at_threshold: bool,
};

const DriveDetail = struct {
    id: []const u8,
    label: []const u8,
    model: []const u8,
    serial: []const u8,
    device_path: []const u8,
    capacity_bytes: u64,
    created_at: []const u8,
    updated_at: []const u8,
    verdict: verdict_mod.Verdict,
    reasons: []const ReasonOut,
    latest_sample: ?SampleOut,
    hottest_24h: ?i32,
    attribute_count: usize,
    attributes: []const AttributeOut,
};

const TemperatureResponse = struct {
    window: []const u8,
    count: usize,
    current: ?i32,
    min: ?i32,
    max: ?i32,
    samples: []const SampleOut,
};

const ThresholdResponse = struct {
    threshold: u8,
    row_verdict: verdict_mod.Verdict,
    drive_verdict: verdict_mod.Verdict,
    reasons: []const ReasonOut,
};

// ------------------------------------------------------------------ routing

pub fn handle(c: *Ctx) void {
    if (std.mem.eql(u8, c.path, "/api/login")) {
        if (c.method != .POST) return methodNotAllowed(c, "POST");
        return login(c);
    }

    if (c.session == null) return c.json(.unauthorized, ErrorBody{ .@"error" = "unauthenticated" });

    if (std.mem.eql(u8, c.path, "/api/logout")) {
        if (c.method != .POST) return methodNotAllowed(c, "POST");
        return logout(c);
    }
    if (std.mem.eql(u8, c.path, "/api/me")) {
        if (c.method != .GET and c.method != .HEAD) return methodNotAllowed(c, "GET");
        return me(c);
    }
    if (std.mem.eql(u8, c.path, "/api/drives")) {
        return switch (c.method) {
            .GET, .HEAD => listDrives(c),
            .POST => createDrive(c),
            else => methodNotAllowed(c, "GET, POST"),
        };
    }
    if (std.mem.eql(u8, c.path, "/api/ingest/smart")) {
        if (c.method != .POST) return methodNotAllowed(c, "POST");
        return ingest(c);
    }
    if (std.mem.startsWith(u8, c.path, "/api/drives/")) return driveRoutes(c);

    c.json(.not_found, ErrorBody{ .@"error" = "not_found" });
}

fn driveRoutes(c: *Ctx) void {
    const rest = c.path["/api/drives/".len..];
    var it = std.mem.splitScalar(u8, rest, '/');
    const id = it.next() orelse "";
    if (id.len == 0) return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });

    const second = it.next();
    if (second == null) {
        return switch (c.method) {
            .GET, .HEAD => getDrive(c, id),
            .PUT => updateDrive(c, id),
            .DELETE => deleteDrive(c, id),
            else => methodNotAllowed(c, "GET, PUT, DELETE"),
        };
    }
    const third = it.next();
    if (std.mem.eql(u8, second.?, "temperature") and third == null) {
        if (c.method != .GET and c.method != .HEAD) return methodNotAllowed(c, "GET");
        return temperature(c, id);
    }
    if (std.mem.eql(u8, second.?, "attributes") and third != null) {
        if (it.next() != null) return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });
        if (c.method != .PUT) return methodNotAllowed(c, "PUT");
        return putThreshold(c, id, third.?);
    }
    c.json(.not_found, ErrorBody{ .@"error" = "not_found" });
}

fn methodNotAllowed(c: *Ctx, allow: []const u8) void {
    c.jsonRaw(.method_not_allowed, "{\"error\":\"method_not_allowed\"}", &.{
        .{ .name = "allow", .value = allow },
    });
}

// -------------------------------------------------------------------- auth

const LoginBody = struct {
    email: ?[]const u8 = null,
    password: ?[]const u8 = null,
};

const LoginLimiter = struct {
    mutex: std.Thread.Mutex = .{},
    entries: [64]Entry = [_]Entry{.{}} ** 64,
    cursor: usize = 0,

    const Entry = struct { key: u64 = 0, window: i64 = 0, count: u32 = 0 };

    /// Ten attempts per minute per client address; a fixed window keeps the
    /// bookkeeping trivial and the 429 honest.
    fn allow(self: *LoginLimiter, key: u64, now: i64) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        const window = @divFloor(now, 60);

        for (&self.entries) |*entry| {
            if (entry.key == key and entry.window == window) {
                entry.count += 1;
                return entry.count <= 10;
            }
        }
        var slot: *Entry = &self.entries[self.cursor % self.entries.len];
        self.cursor +%= 1;
        for (&self.entries) |*entry| {
            if (entry.window != window) {
                slot = entry;
                break;
            }
        }
        slot.* = .{ .key = key, .window = window, .count = 1 };
        return true;
    }
};

var login_limiter: LoginLimiter = .{};

fn login(c: *Ctx) void {
    const body = c.readBody() catch return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    const parsed = std.json.parseFromSlice(LoginBody, c.arena, body, .{ .ignore_unknown_fields = true }) catch {
        return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    };

    if (!login_limiter.allow(c.clientKey(), timeutil.now())) {
        return c.json(.too_many_requests, ErrorBody{ .@"error" = "too_many_attempts" });
    }

    const email = std.mem.trim(u8, parsed.value.email orelse "", " \t\r\n");
    const password = parsed.value.password orelse "";

    var fields: std.ArrayListUnmanaged(FieldError) = .{};
    if (email.len == 0) fields.append(c.arena, .{ .name = "email", .message = "Email is required" }) catch {};
    if (password.len == 0) fields.append(c.arena, .{ .name = "password", .message = "Password is required" }) catch {};
    if (fields.items.len > 0) return validationFailed(c, fields.items);

    const store = c.app.store;
    store.mutex.lock();
    const user = store.findUserByLogin(email);
    var verified = false;
    var canonical_email: []const u8 = "";
    if (user) |u| {
        verified = auth.verifyPassword(u.password_hash, u.password_salt, u.iterations, password);
        canonical_email = u.email;
    } else {
        // Spend the same time on an unknown account so the response does not
        // reveal whether the email exists.
        _ = auth.passwordDigest(password, "unknown-account-salt", auth.iterations);
    }
    store.mutex.unlock();

    if (!verified) return c.json(.unauthorized, ErrorBody{ .@"error" = "invalid_credentials" });

    const token = auth.signSession(c.arena, store.signing_secret, canonical_email, timeutil.now() + auth.session_ttl_seconds) catch |err|
        return c.serverError("signing session", err);
    const cookie = std.fmt.allocPrint(c.arena, "{s}={s}; Path=/; HttpOnly; SameSite=Strict; Max-Age={d}", .{
        auth.session_cookie, token, auth.session_ttl_seconds,
    }) catch |err| return c.serverError("building cookie", err);

    c.jsonWithHeaders(.ok, struct { email: []const u8 }{ .email = canonical_email }, &.{
        .{ .name = "set-cookie", .value = cookie },
    });
}

fn logout(c: *Ctx) void {
    c.send(.no_content, "application/json; charset=utf-8", "", &.{
        .{ .name = "set-cookie", .value = "dw_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0" },
    });
}

fn me(c: *Ctx) void {
    const session = c.session orelse return c.json(.unauthorized, ErrorBody{ .@"error" = "unauthenticated" });
    c.json(.ok, struct { email: []const u8 }{ .email = session.email });
}

// ------------------------------------------------------------------ drives

fn listDrives(c: *Ctx) void {
    const store = c.app.store;
    const now = timeutil.now();

    store.mutex.lock();
    defer store.mutex.unlock();

    var summaries: std.ArrayListUnmanaged(DriveSummary) = .{};
    for (store.drives.items) |drive| {
        const summary = buildSummary(c.arena, store, &drive, now) catch |err|
            return c.serverError("building drive summary", err);
        summaries.append(c.arena, summary) catch |err| return c.serverError("collecting drives", err);
    }
    std.mem.sort(DriveSummary, summaries.items, {}, summaryLessThan);
    c.json(.ok, summaries.items);
}

fn getDrive(c: *Ctx, id: []const u8) void {
    const store = c.app.store;
    const now = timeutil.now();

    store.mutex.lock();
    defer store.mutex.unlock();

    const drive = store.driveById(id) orelse return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });
    const detail = buildDetail(c.arena, store, drive, now) catch |err|
        return c.serverError("building drive detail", err);
    c.json(.ok, detail);
}

const CreateBody = struct {
    label: ?[]const u8 = null,
    model: ?[]const u8 = null,
    serial: ?[]const u8 = null,
    device_path: ?[]const u8 = null,
    capacity_bytes: ?u64 = null,
    capacity_gb: ?u64 = null,
    temperature: ?i64 = null,
};

fn createDrive(c: *Ctx) void {
    const body = c.readBody() catch return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    const parsed = std.json.parseFromSlice(CreateBody, c.arena, body, .{ .ignore_unknown_fields = true }) catch {
        return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    };
    const input = parsed.value;

    const store = c.app.store;
    store.mutex.lock();
    defer store.mutex.unlock();

    var fields: std.ArrayListUnmanaged(FieldError) = .{};
    const label = requiredText(&fields, c.arena, "label", input.label, "Label is required", 80);
    const model = requiredText(&fields, c.arena, "model", input.model, "Model is required", 80);
    const serial = requiredText(&fields, c.arena, "serial", input.serial, "Serial is required", 64);
    const device_path = requiredText(&fields, c.arena, "device_path", input.device_path, "Device path is required", 120);

    if (device_path) |path| {
        if (!std.mem.startsWith(u8, path, "/")) {
            fields.append(c.arena, .{ .name = "device_path", .message = "Device path must start with /" }) catch {};
        }
    }
    if (serial) |value| {
        if (store.driveBySerial(value) != null) {
            fields.append(c.arena, .{ .name = "serial", .message = "That serial is already registered" }) catch {};
        }
    }

    const temperature_celsius = input.temperature orelse -1;
    if (temperature_celsius < 0 or temperature_celsius > 100) {
        fields.append(c.arena, .{ .name = "temperature", .message = "Temperature must be a whole number between 0 and 100" }) catch {};
    }
    if (fields.items.len > 0) return validationFailed(c, fields.items);

    const capacity = input.capacity_bytes orelse blk: {
        const gb = input.capacity_gb orelse 0;
        break :blk gb * 1_000_000_000;
    };

    const drive = store.createDrive(.{
        .label = label.?,
        .model = model.?,
        .serial = serial.?,
        .device_path = device_path.?,
        .capacity_bytes = capacity,
        .temperature = @intCast(temperature_celsius),
    }) catch |err| return c.serverError("creating drive", err);

    const summary = buildSummary(c.arena, store, drive, timeutil.now()) catch |err|
        return c.serverError("building drive summary", err);
    c.json(.created, summary);
}

fn updateDrive(c: *Ctx, id: []const u8) void {
    const body = c.readBody() catch return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    const parsed = std.json.parseFromSlice(CreateBody, c.arena, body, .{ .ignore_unknown_fields = true }) catch {
        return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    };
    const input = parsed.value;

    const store = c.app.store;
    store.mutex.lock();
    defer store.mutex.unlock();

    const drive = store.driveById(id) orelse return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });

    var fields: std.ArrayListUnmanaged(FieldError) = .{};
    const label = requiredText(&fields, c.arena, "label", input.label, "Label is required", 80);
    const model = requiredText(&fields, c.arena, "model", input.model, "Model is required", 80);
    const serial = requiredText(&fields, c.arena, "serial", input.serial, "Serial is required", 64);
    const device_path = requiredText(&fields, c.arena, "device_path", input.device_path, "Device path is required", 120);

    if (device_path) |path| {
        if (!std.mem.startsWith(u8, path, "/")) {
            fields.append(c.arena, .{ .name = "device_path", .message = "Device path must start with /" }) catch {};
        }
    }
    if (serial) |value| {
        if (store.driveBySerial(value)) |existing| {
            if (!std.mem.eql(u8, existing.id, drive.id)) {
                fields.append(c.arena, .{ .name = "serial", .message = "That serial is already registered" }) catch {};
            }
        }
    }
    if (fields.items.len > 0) return validationFailed(c, fields.items);

    store.updateDriveIdentity(drive, label.?, model.?, serial.?, device_path.?) catch |err|
        return c.serverError("updating drive", err);

    const summary = buildSummary(c.arena, store, drive, timeutil.now()) catch |err|
        return c.serverError("building drive summary", err);
    c.json(.ok, summary);
}

fn deleteDrive(c: *Ctx, id: []const u8) void {
    const store = c.app.store;
    store.mutex.lock();
    defer store.mutex.unlock();

    const removed = store.deleteDrive(id) catch |err| return c.serverError("deleting drive", err);
    if (!removed) return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });
    c.send(.no_content, "application/json; charset=utf-8", "", &.{});
}

// ------------------------------------------------------------- temperature

const WindowSpec = struct { label: []const u8, seconds: i64 };

fn windowFromQuery(raw: ?[]const u8) ?WindowSpec {
    const value = raw orelse return .{ .label = "24h", .seconds = 24 * 60 * 60 };
    if (std.mem.eql(u8, value, "24h")) return .{ .label = "24h", .seconds = 24 * 60 * 60 };
    if (std.mem.eql(u8, value, "7d")) return .{ .label = "7d", .seconds = 7 * 24 * 60 * 60 };
    if (std.mem.eql(u8, value, "14d")) return .{ .label = "14d", .seconds = 14 * 24 * 60 * 60 };
    return null;
}

fn temperature(c: *Ctx, id: []const u8) void {
    const window = windowFromQuery(c.queryParam("window")) orelse {
        return c.json(.bad_request, struct {
            @"error": []const u8,
            allowed: []const []const u8,
        }{ .@"error" = "invalid_window", .allowed = &.{ "24h", "7d", "14d" } });
    };

    const store = c.app.store;
    const now = timeutil.now();

    store.mutex.lock();
    defer store.mutex.unlock();

    _ = store.driveById(id) orelse return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });

    const all = store.samplesFor(c.arena, id) catch |err| return c.serverError("reading samples", err);
    var kept: std.ArrayListUnmanaged(SampleOut) = .{};
    var current: ?i32 = null;
    var min: ?i32 = null;
    var max: ?i32 = null;
    for (all) |sample| {
        const recorded = timeutil.parseIso(sample.recorded_at) catch continue;
        if (recorded < now - window.seconds) continue;
        kept.append(c.arena, .{ .recorded_at = sample.recorded_at, .celsius = sample.celsius }) catch |err|
            return c.serverError("collecting samples", err);
        current = sample.celsius;
        if (min == null or sample.celsius < min.?) min = sample.celsius;
        if (max == null or sample.celsius > max.?) max = sample.celsius;
    }

    c.json(.ok, TemperatureResponse{
        .window = window.label,
        .count = kept.items.len,
        .current = current,
        .min = min,
        .max = max,
        .samples = kept.items,
    });
}

// -------------------------------------------------------------- thresholds

const ThresholdBody = struct { threshold: ?i64 = null };

fn putThreshold(c: *Ctx, drive_id: []const u8, attribute_id: []const u8) void {
    const body = c.readBody() catch return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    const parsed = std.json.parseFromSlice(ThresholdBody, c.arena, body, .{ .ignore_unknown_fields = true }) catch {
        return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    };

    const store = c.app.store;
    store.mutex.lock();
    defer store.mutex.unlock();

    _ = store.driveById(drive_id) orelse return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });

    var target: ?*models.SmartAttribute = null;
    for (store.attributes.items) |*attribute| {
        if (!std.mem.eql(u8, attribute.drive_id, drive_id)) continue;
        if (std.mem.eql(u8, attribute.id, attribute_id)) target = attribute;
    }
    const attribute = target orelse return c.json(.not_found, ErrorBody{ .@"error" = "not_found" });

    const raw = parsed.value.threshold orelse -1;
    if (raw < 0 or raw > 255) {
        return c.json(.bad_request, struct {
            @"error": []const u8,
            field: []const u8,
            message: []const u8,
        }{
            .@"error" = "invalid_threshold",
            .field = "threshold",
            .message = "Threshold must be a whole number between 0 and 255",
        });
    }

    store.setAttributeThreshold(attribute, @intCast(raw)) catch |err| return c.serverError("saving threshold", err);

    const attrs = store.attrsFor(c.arena, drive_id) catch |err| return c.serverError("reading attributes", err);
    const samples = store.samplesFor(c.arena, drive_id) catch |err| return c.serverError("reading samples", err);
    const evaluation = verdict_mod.evaluate(c.arena, attrs, samples, timeutil.now()) catch |err|
        return c.serverError("grading drive", err);

    var reasons = c.arena.alloc(ReasonOut, evaluation.reasons.len) catch |err| return c.serverError("reasons", err);
    for (evaluation.reasons, 0..) |reason, i| {
        reasons[i] = .{ .code = reason.code, .message = reason.message };
    }

    var row: ?*models.SmartAttribute = null;
    for (attrs) |*candidate| {
        if (std.mem.eql(u8, candidate.id, attribute.id)) row = candidate;
    }
    const row_verdict = if (row) |r| verdict_mod.rowVerdict(r.*) else .passed;

    c.json(.ok, ThresholdResponse{
        .threshold = attribute.threshold,
        .row_verdict = row_verdict,
        .drive_verdict = evaluation.verdict,
        .reasons = reasons,
    });
}

// ------------------------------------------------------------------ ingest

const IngestAttr = struct {
    id: ?u32 = null,
    value: ?i64 = null,
    worst: ?i64 = null,
    threshold: ?i64 = null,
    raw: ?i64 = null,
};

const IngestBody = struct {
    serial: ?[]const u8 = null,
    temperature: ?i64 = null,
    attributes: ?[]const IngestAttr = null,
};

fn ingest(c: *Ctx) void {
    const body = c.readBody() catch return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    const parsed = std.json.parseFromSlice(IngestBody, c.arena, body, .{ .ignore_unknown_fields = true }) catch {
        return c.json(.bad_request, ErrorBody{ .@"error" = "invalid_body" });
    };
    const input = parsed.value;
    const serial = std.mem.trim(u8, input.serial orelse "", " \t\r\n");
    if (serial.len == 0) return c.json(.bad_request, ErrorBody{ .@"error" = "missing_serial" });

    const store = c.app.store;
    store.mutex.lock();
    defer store.mutex.unlock();

    const drive = store.driveBySerial(serial) orelse return c.json(.not_found, ErrorBody{ .@"error" = "unknown_drive" });
    const now_iso = timeutil.isoAlloc(c.arena, timeutil.now()) catch |err| return c.serverError("timestamp", err);

    var sample: ?SampleOut = null;
    if (input.temperature) |value| {
        if (value < 0 or value > 100) {
            return c.json(.bad_request, struct { @"error": []const u8, field: []const u8 }{ .@"error" = "invalid_temperature", .field = "temperature" });
        }
        store.appendSample(drive.id, @intCast(value), timeutil.now()) catch |err| return c.serverError("appending sample", err);
        sample = .{ .recorded_at = now_iso, .celsius = @intCast(value) };
    }

    if (input.attributes) |attributes| {
        for (attributes) |incoming| {
            const smart_id = incoming.id orelse continue;
            const attribute = store.attributeBySmartId(drive.id, smart_id) orelse continue;
            if (incoming.value) |value| attribute.normalized_value = clampByte(value);
            if (incoming.worst) |value| attribute.worst = clampByte(value);
            if (incoming.threshold) |value| attribute.threshold = clampByte(value);
            if (incoming.raw) |value| attribute.raw_value = value;
            attribute.updated_at = now_iso;
        }
    }

    store.touchDrive(drive) catch |err| return c.serverError("touching drive", err);
    store.save() catch |err| return c.serverError("saving ingest", err);

    const attrs = store.attrsFor(c.arena, drive.id) catch |err| return c.serverError("reading attributes", err);
    const samples = store.samplesFor(c.arena, drive.id) catch |err| return c.serverError("reading samples", err);
    const evaluation = verdict_mod.evaluate(c.arena, attrs, samples, timeutil.now()) catch |err|
        return c.serverError("grading drive", err);

    var reasons = c.arena.alloc(ReasonOut, evaluation.reasons.len) catch |err| return c.serverError("reasons", err);
    for (evaluation.reasons, 0..) |reason, i| {
        reasons[i] = .{ .code = reason.code, .message = reason.message };
    }

    c.json(.ok, struct {
        drive_id: []const u8,
        verdict: verdict_mod.Verdict,
        reasons: []const ReasonOut,
        sample: ?SampleOut,
    }{
        .drive_id = drive.id,
        .verdict = evaluation.verdict,
        .reasons = reasons,
        .sample = sample,
    });
}

// ------------------------------------------------------------------ helpers

fn clampByte(value: i64) u8 {
    if (value < 0) return 0;
    if (value > 255) return 255;
    return @intCast(value);
}

fn requiredText(
    fields: *std.ArrayListUnmanaged(FieldError),
    alloc: std.mem.Allocator,
    name: []const u8,
    value: ?[]const u8,
    missing_message: []const u8,
    max_len: usize,
) ?[]const u8 {
    const raw = std.mem.trim(u8, value orelse "", " \t\r\n");
    if (raw.len == 0) {
        fields.append(alloc, .{ .name = name, .message = missing_message }) catch {};
        return null;
    }
    if (raw.len > max_len) {
        fields.append(alloc, .{ .name = name, .message = "That value is too long" }) catch {};
        return null;
    }
    return raw;
}

fn validationFailed(c: *Ctx, fields: []const FieldError) void {
    var buf: std.ArrayListUnmanaged(u8) = .{};
    const writer = buf.writer(c.arena);

    writeValidationBody(writer, fields) catch |err| return c.serverError("encoding validation errors", err);
    c.jsonRaw(.bad_request, buf.items, &.{});
}

fn writeValidationBody(writer: anytype, fields: []const FieldError) !void {
    try writer.writeAll("{\"error\":\"validation\",\"fields\":{");
    for (fields, 0..) |field, index| {
        if (index > 0) try writer.writeByte(',');
        try std.json.stringify(field.name, .{}, writer);
        try writer.writeByte(':');
        try std.json.stringify(field.message, .{}, writer);
    }
    try writer.writeAll("}}");
}

fn reasonsOut(alloc: std.mem.Allocator, reasons: []const verdict_mod.Reason) ![]const ReasonOut {
    const out = try alloc.alloc(ReasonOut, reasons.len);
    for (reasons, 0..) |reason, index| {
        out[index] = .{ .code = reason.code, .message = reason.message };
    }
    return out;
}

fn buildSummary(
    alloc: std.mem.Allocator,
    store: anytype,
    drive: *const models.Drive,
    now: i64,
) !DriveSummary {
    const attrs = try store.attrsFor(alloc, drive.id);
    const samples = try store.samplesFor(alloc, drive.id);
    const evaluation = try verdict_mod.evaluate(alloc, attrs, samples, now);

    return .{
        .id = drive.id,
        .label = drive.label,
        .model = drive.model,
        .serial = drive.serial,
        .device_path = drive.device_path,
        .capacity_bytes = drive.capacity_bytes,
        .created_at = drive.created_at,
        .updated_at = drive.updated_at,
        .verdict = evaluation.verdict,
        .reasons = try reasonsOut(alloc, evaluation.reasons),
        .latest_sample = if (store.latestSample(drive.id)) |sample|
            SampleOut{ .recorded_at = sample.recorded_at, .celsius = sample.celsius }
        else
            null,
        .hottest_24h = verdict_mod.hottestInWindow(samples, now, verdict_mod.temperature_window_seconds),
        .attribute_count = attrs.len,
    };
}

fn buildDetail(
    alloc: std.mem.Allocator,
    store: anytype,
    drive: *const models.Drive,
    now: i64,
) !DriveDetail {
    const attrs = try store.attrsFor(alloc, drive.id);
    const samples = try store.samplesFor(alloc, drive.id);
    const evaluation = try verdict_mod.evaluate(alloc, attrs, samples, now);

    const attributes = try alloc.alloc(AttributeOut, attrs.len);
    for (attrs, 0..) |attribute, index| {
        attributes[index] = .{
            .id = attribute.id,
            .smart_id = attribute.smart_id,
            .name = attribute.name,
            .attr_type = attribute.attr_type.label(),
            .normalized_value = attribute.normalized_value,
            .worst = attribute.worst,
            .threshold = attribute.threshold,
            .raw_value = attribute.raw_value,
            .row_verdict = verdict_mod.rowVerdict(attribute),
            .at_threshold = attribute.normalized_value <= attribute.threshold,
        };
    }

    return .{
        .id = drive.id,
        .label = drive.label,
        .model = drive.model,
        .serial = drive.serial,
        .device_path = drive.device_path,
        .capacity_bytes = drive.capacity_bytes,
        .created_at = drive.created_at,
        .updated_at = drive.updated_at,
        .verdict = evaluation.verdict,
        .reasons = try reasonsOut(alloc, evaluation.reasons),
        .latest_sample = if (store.latestSample(drive.id)) |sample|
            SampleOut{ .recorded_at = sample.recorded_at, .celsius = sample.celsius }
        else
            null,
        .hottest_24h = verdict_mod.hottestInWindow(samples, now, verdict_mod.temperature_window_seconds),
        .attribute_count = attrs.len,
        .attributes = attributes,
    };
}

fn summaryLessThan(_: void, a: DriveSummary, b: DriveSummary) bool {
    if (a.verdict.rank() != b.verdict.rank()) return a.verdict.rank() < b.verdict.rank();
    return std.mem.order(u8, a.label, b.label) == .lt;
}

test "invalid windows are rejected" {
    try std.testing.expect(windowFromQuery(null) != null);
    try std.testing.expect(windowFromQuery("24h") != null);
    try std.testing.expect(windowFromQuery("7d") != null);
    try std.testing.expect(windowFromQuery("14d") != null);
    try std.testing.expect(windowFromQuery("30d") == null);
    try std.testing.expectEqual(@as(i64, 14 * 24 * 60 * 60), windowFromQuery("14d").?.seconds);
}

test "clampByte" {
    try std.testing.expectEqual(@as(u8, 0), clampByte(-5));
    try std.testing.expectEqual(@as(u8, 255), clampByte(999));
    try std.testing.expectEqual(@as(u8, 42), clampByte(42));
}

test "validation body is well-formed json" {
    const fields = [_]FieldError{
        .{ .name = "label", .message = "Label is required" },
        .{ .name = "temperature", .message = "Temperature must be a whole number between 0 and 100" },
    };
    var buf: std.ArrayListUnmanaged(u8) = .{};
    try writeValidationBody(buf.writer(std.testing.allocator), &fields);
    defer buf.deinit(std.testing.allocator);

    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, buf.items, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("validation", parsed.value.object.get("error").?.string);
    try std.testing.expectEqualStrings("Label is required", parsed.value.object.get("fields").?.object.get("label").?.string);
}
