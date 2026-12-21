//! End-to-end API contract test: boots the real HTTP server on an ephemeral
//! port and walks the flow the plan's smoke script walks — login, drives,
//! windowed temperature, threshold edit, create, ingest, delete.

const std = @import("std");
const ctxmod = @import("ctx.zig");
const server_mod = @import("server.zig");
const store_mod = @import("store.zig");
const seed = @import("seed.zig");

const Reply = struct {
    status: std.http.Status,
    body: []u8,
    location: ?[]u8,
    cookie: ?[]u8,
    is_html: bool,
};

fn call(
    alloc: std.mem.Allocator,
    client: *std.http.Client,
    method: std.http.Method,
    url: []const u8,
    body: ?[]const u8,
    cookie: ?[]const u8,
) !Reply {
    const uri = try std.Uri.parse(url);
    var header_buffer: [16 * 1024]u8 = undefined;
    var headers: std.ArrayListUnmanaged(std.http.Header) = .{};
    defer headers.deinit(alloc);
    if (body != null) try headers.append(alloc, .{ .name = "content-type", .value = "application/json" });
    if (cookie) |value| try headers.append(alloc, .{ .name = "cookie", .value = value });

    var req = try client.open(method, uri, .{
        .server_header_buffer = &header_buffer,
        .extra_headers = headers.items,
        .redirect_behavior = .unhandled,
    });
    defer req.deinit();

    if (body) |payload| req.transfer_encoding = .{ .content_length = payload.len };
    try req.send();
    if (body) |payload| try req.writeAll(payload);
    try req.finish();
    try req.wait();

    const text = try req.reader().readAllAlloc(alloc, 4 * 1024 * 1024);

    var location: ?[]u8 = null;
    var cookie_out: ?[]u8 = null;
    var is_html = false;
    var iterator = req.response.iterateHeaders();
    while (iterator.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "location")) {
            location = try alloc.dupe(u8, header.value);
        } else if (std.ascii.eqlIgnoreCase(header.name, "content-type")) {
            is_html = std.mem.indexOf(u8, header.value, "text/html") != null;
        } else if (std.ascii.eqlIgnoreCase(header.name, "set-cookie")) {
            const end = std.mem.indexOfScalar(u8, header.value, ';') orelse header.value.len;
            cookie_out = try alloc.dupe(u8, header.value[0..end]);
        }
    }

    return .{ .status = req.response.status, .body = text, .location = location, .cookie = cookie_out, .is_html = is_html };
}

fn json(alloc: std.mem.Allocator, body: []const u8) !std.json.Parsed(std.json.Value) {
    return std.json.parseFromSlice(std.json.Value, alloc, body, .{});
}

test "end to end: auth gate, drives, temperature windows, threshold, create, ingest, delete" {
    const alloc = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    tmp.dir.makePath("data") catch {};
    const path = try std.fmt.allocPrint(alloc, ".zig-cache/tmp/{s}/data/db.json", .{tmp.sub_path[0..]});
    defer alloc.free(path);

    const store = try store_mod.Store.open(alloc, path);
    defer store.deinit();
    try seed.ensureSeed(store);

    var app = ctxmod.App{ .gpa = alloc, .store = store };

    const address = try std.net.Address.parseIp("127.0.0.1", 0);
    var listener = try address.listen(.{ .reuse_address = true });
    defer listener.deinit();
    const port = listener.listen_address.getPort();

    const thread = try std.Thread.spawn(.{}, server_mod.acceptLoop, .{ &app, &listener });
    thread.detach();

    var client = std.http.Client{ .allocator = alloc };
    defer client.deinit();

    const base = try std.fmt.allocPrint(alloc, "http://127.0.0.1:{d}", .{port});
    defer alloc.free(base);

    // --- every page route except /login redirects an anonymous visitor
    {
        const gated = [_][]const u8{ "/", "/index.html", "/app", "/home", "/drives/abc123", "/nope" };
        for (gated) |entry| {
            const url = try std.fmt.allocPrint(alloc, "{s}{s}", .{ base, entry });
            defer alloc.free(url);
            const expected = try std.fmt.allocPrint(alloc, "/login?next={s}", .{entry});
            defer alloc.free(expected);

            const reply = try call(alloc, &client, .GET, url, null, null);
            defer alloc.free(reply.body);
            defer if (reply.location) |value| alloc.free(value);

            try std.testing.expectEqual(std.http.Status.see_other, reply.status);
            try std.testing.expectEqualStrings(expected, reply.location.?);
            try std.testing.expect(reply.is_html);
            try std.testing.expect(std.mem.indexOf(u8, reply.body, "Sign in required") != null);
        }
    }

    // --- the login page itself is public and carries the demo hint
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/login", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .GET, url, null, null);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);
        try std.testing.expect(std.mem.indexOf(u8, reply.body, "cenius@cenius.ai") != null);
    }

    // --- the stylesheet is public
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/static/app.css", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .GET, url, null, null);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);
        try std.testing.expect(reply.body.len > 1000);
    }

    // --- the API is closed without a session
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/drives", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .GET, url, null, null);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.unauthorized, reply.status);
        try std.testing.expect(std.mem.indexOf(u8, reply.body, "unauthenticated") != null);
    }

    // --- wrong password is a single non-enumerating error
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/login", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .POST, url, "{\"email\":\"cenius@cenius.ai\",\"password\":\"nope\"}", null);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.unauthorized, reply.status);
        try std.testing.expect(std.mem.indexOf(u8, reply.body, "invalid_credentials") != null);
        try std.testing.expect(reply.cookie == null);
    }

    // --- the demo credential signs in
    var cookie: []u8 = undefined;
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/login", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .POST, url, "{\"email\":\"cenius@cenius.ai\",\"password\":\"cenius\"}", null);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);
        try std.testing.expect(std.mem.indexOf(u8, reply.body, "cenius@cenius.ai") != null);
        cookie = reply.cookie.?;
    }
    defer alloc.free(cookie);

    // --- the gated overview now renders
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .GET, url, null, cookie);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);
        try std.testing.expect(std.mem.indexOf(u8, reply.body, "Diskwatch") != null);
    }

    // --- four drives, failing first
    var first_drive_id: []u8 = undefined;
    defer alloc.free(first_drive_id);
    var drive_count: usize = 0;
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/drives", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .GET, url, null, cookie);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);

        var parsed = try json(alloc, reply.body);
        defer parsed.deinit();
        const drives = parsed.value.array.items;
        drive_count = drives.len;
        try std.testing.expectEqual(@as(usize, 4), drives.len);
        try std.testing.expectEqualStrings("failing", drives[0].object.get("verdict").?.string);
        first_drive_id = try alloc.dupe(u8, drives[0].object.get("id").?.string);
    }

    // --- 14d window holds more samples than 24h, and an unknown window is a 400
    {
        const url_24h = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}/temperature?window=24h", .{ base, first_drive_id });
        defer alloc.free(url_24h);
        const url_14d = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}/temperature?window=14d", .{ base, first_drive_id });
        defer alloc.free(url_14d);
        const url_bad = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}/temperature?window=30d", .{ base, first_drive_id });
        defer alloc.free(url_bad);

        const reply_24h = try call(alloc, &client, .GET, url_24h, null, cookie);
        defer alloc.free(reply_24h.body);
        const reply_14d = try call(alloc, &client, .GET, url_14d, null, cookie);
        defer alloc.free(reply_14d.body);
        const reply_bad = try call(alloc, &client, .GET, url_bad, null, cookie);
        defer alloc.free(reply_bad.body);

        try std.testing.expectEqual(std.http.Status.ok, reply_24h.status);
        try std.testing.expectEqual(std.http.Status.ok, reply_14d.status);
        try std.testing.expectEqual(std.http.Status.bad_request, reply_bad.status);

        var parsed_24h = try json(alloc, reply_24h.body);
        defer parsed_24h.deinit();
        var parsed_14d = try json(alloc, reply_14d.body);
        defer parsed_14d.deinit();

        const count_24h = parsed_24h.value.object.get("count").?.integer;
        const count_14d = parsed_14d.value.object.get("count").?.integer;
        try std.testing.expect(count_14d > count_24h);
        try std.testing.expect(parsed_24h.value.object.get("min").?.integer <= parsed_24h.value.object.get("max").?.integer);

        var parsed_bad = try json(alloc, reply_bad.body);
        defer parsed_bad.deinit();
        try std.testing.expectEqualStrings("invalid_window", parsed_bad.value.object.get("error").?.string);
    }

    // --- threshold edit recomputes the row and the drive verdict in one response
    {
        const url_detail = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}", .{ base, first_drive_id });
        defer alloc.free(url_detail);
        const detail_reply = try call(alloc, &client, .GET, url_detail, null, cookie);
        defer alloc.free(detail_reply.body);

        var detail = try json(alloc, detail_reply.body);
        defer detail.deinit();
        const attributes = detail.value.object.get("attributes").?.array.items;
        try std.testing.expectEqual(@as(usize, 9), attributes.len);

        var target_id: []const u8 = "";
        for (attributes) |attribute| {
            if (attribute.object.get("smart_id").?.integer == 190) target_id = attribute.object.get("id").?.string;
        }
        try std.testing.expect(target_id.len > 0);

        const url_put = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}/attributes/{s}", .{ base, first_drive_id, target_id });
        defer alloc.free(url_put);
        const reply = try call(alloc, &client, .PUT, url_put, "{\"threshold\":60}", cookie);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.ok, reply.status);

        var parsed = try json(alloc, reply.body);
        defer parsed.deinit();
        const object = parsed.value.object;
        try std.testing.expectEqual(@as(i64, 60), object.get("threshold").?.integer);
        try std.testing.expectEqualStrings("warning", object.get("row_verdict").?.string);
        try std.testing.expectEqualStrings("failing", object.get("drive_verdict").?.string);
        try std.testing.expect(object.get("reasons").?.array.items.len >= 1);

        // out-of-range threshold is a field-level 400
        const bad_reply = try call(alloc, &client, .PUT, url_put, "{\"threshold\":300}", cookie);
        defer alloc.free(bad_reply.body);
        try std.testing.expectEqual(std.http.Status.bad_request, bad_reply.status);
        var bad = try json(alloc, bad_reply.body);
        defer bad.deinit();
        try std.testing.expectEqualStrings("invalid_threshold", bad.value.object.get("error").?.string);
    }

    // --- create a drive with the standard template, then delete it
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/drives", .{base});
        defer alloc.free(url);
        const payload =
            "{\"label\":\"Spare bay\",\"model\":\"WD80EFAX\",\"serial\":\"SN-E2E-1\"," ++
            "\"device_path\":\"/dev/sdd\",\"capacity_gb\":8000,\"temperature\":41}";
        const reply = try call(alloc, &client, .POST, url, payload, cookie);
        defer alloc.free(reply.body);
        try std.testing.expectEqual(std.http.Status.created, reply.status);

        var parsed = try json(alloc, reply.body);
        defer parsed.deinit();
        const created = parsed.value.object;
        try std.testing.expectEqualStrings("passed", created.get("verdict").?.string);
        try std.testing.expectEqual(@as(i64, 41), created.get("latest_sample").?.object.get("celsius").?.integer);

        const new_id = try alloc.dupe(u8, created.get("id").?.string);
        defer alloc.free(new_id);

        const detail_url = try std.fmt.allocPrint(alloc, "{s}/api/drives/{s}", .{ base, new_id });
        defer alloc.free(detail_url);
        const detail_reply = try call(alloc, &client, .GET, detail_url, null, cookie);
        defer alloc.free(detail_reply.body);
        var detail = try json(alloc, detail_reply.body);
        defer detail.deinit();
        try std.testing.expectEqual(@as(usize, 9), detail.value.object.get("attributes").?.array.items.len);

        // invalid create is a field-level 400
        const bad_reply = try call(alloc, &client, .POST, url, "{\"label\":\"\",\"temperature\":\"\"}", cookie);
        defer alloc.free(bad_reply.body);
        try std.testing.expectEqual(std.http.Status.bad_request, bad_reply.status);

        const delete_reply = try call(alloc, &client, .DELETE, detail_url, null, cookie);
        defer alloc.free(delete_reply.body);
        try std.testing.expectEqual(std.http.Status.no_content, delete_reply.status);

        const gone_reply = try call(alloc, &client, .GET, detail_url, null, cookie);
        defer alloc.free(gone_reply.body);
        try std.testing.expectEqual(std.http.Status.not_found, gone_reply.status);
    }

    // --- ingest appends a sample for a known serial and 404s for an unknown one
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/ingest/smart", .{base});
        defer alloc.free(url);

        const ok_reply = try call(alloc, &client, .POST, url,
            "{\"serial\":\"ZL2H9K7Q\",\"temperature\":36,\"attributes\":[{\"id\":9,\"value\":100,\"raw\":16000}]}", cookie);
        defer alloc.free(ok_reply.body);
        try std.testing.expectEqual(std.http.Status.ok, ok_reply.status);
        var parsed = try json(alloc, ok_reply.body);
        defer parsed.deinit();
        try std.testing.expectEqual(@as(i64, 36), parsed.value.object.get("sample").?.object.get("celsius").?.integer);

        const missing_reply = try call(alloc, &client, .POST, url, "{\"serial\":\"does-not-exist\"}", cookie);
        defer alloc.free(missing_reply.body);
        try std.testing.expectEqual(std.http.Status.not_found, missing_reply.status);
        var missing = try json(alloc, missing_reply.body);
        defer missing.deinit();
        try std.testing.expectEqualStrings("unknown_drive", missing.value.object.get("error").?.string);
    }

    // --- sign out clears the cookie and re-closes the gate
    {
        const url = try std.fmt.allocPrint(alloc, "{s}/api/logout", .{base});
        defer alloc.free(url);
        const reply = try call(alloc, &client, .POST, url, null, cookie);
        defer alloc.free(reply.body);
        defer if (reply.cookie) |value| alloc.free(value);
        try std.testing.expectEqual(std.http.Status.no_content, reply.status);

        const page = try std.fmt.allocPrint(alloc, "{s}/", .{base});
        defer alloc.free(page);
        const page_reply = try call(alloc, &client, .GET, page, null, null);
        defer alloc.free(page_reply.body);
        defer if (page_reply.location) |value| alloc.free(value);
        try std.testing.expectEqual(std.http.Status.see_other, page_reply.status);
        try std.testing.expectEqualStrings("/login?next=/", page_reply.location.?);
        try std.testing.expect(page_reply.is_html);
    }

    try std.testing.expectEqual(@as(usize, 4), drive_count);
}
