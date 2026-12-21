//! HTTP plumbing: one thread per connection, a hand-rolled router, and the
//! auth gate that keeps every page except /login and every asset except
//! /static/* behind a session.

const std = @import("std");
const ctxmod = @import("ctx.zig");
const api = @import("api.zig");
const pages = @import("pages.zig");

pub fn handleConnection(app: *ctxmod.App, connection: std.net.Server.Connection) void {
    defer connection.stream.close();
    var read_buffer: [16 * 1024]u8 = undefined;
    var server = std.http.Server.init(connection, &read_buffer);

    while (server.state == .ready) {
        var request = server.receiveHead() catch |err| switch (err) {
            error.HttpConnectionClosing => return,
            else => {
                std.log.debug("dropping connection: {s}", .{@errorName(err)});
                return;
            },
        };
        handleRequest(app, &request);
    }
}

pub fn handleRequest(app: *ctxmod.App, request: *std.http.Server.Request) void {
    var arena_state = std.heap.ArenaAllocator.init(app.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const target = request.head.target;
    var path = target;
    var query: []const u8 = "";
    if (std.mem.indexOfScalar(u8, target, '?')) |index| {
        path = target[0..index];
        query = target[index + 1 ..];
    }

    var ctx = ctxmod.Ctx{
        .app = app,
        .req = request,
        .arena = arena,
        .method = request.head.method,
        .path = path,
        .query = query,
    };
    ctx.loadSession();

    const mutating = switch (ctx.method) {
        .POST, .PUT, .PATCH, .DELETE => true,
        else => false,
    };
    if (mutating and !ctx.originAllowed()) {
        ctx.json(.forbidden, struct { @"error": []const u8 }{ .@"error" = "bad_origin" });
        return;
    }

    if (std.mem.eql(u8, path, "/health")) {
        ctx.text(.ok, "text/plain; charset=utf-8", "ok\n");
        return;
    }
    if (std.mem.eql(u8, path, "/favicon.ico") or std.mem.eql(u8, path, "/favicon.svg")) {
        pages.serveFavicon(&ctx);
        return;
    }
    if (std.mem.startsWith(u8, path, "/static/")) {
        pages.serveAsset(&ctx);
        return;
    }
    if (std.mem.startsWith(u8, path, "/api/")) {
        api.handle(&ctx);
        return;
    }
    pages.servePage(&ctx);
}

/// Test helper: accept loop used by the end-to-end suite.
pub fn acceptLoop(app: *ctxmod.App, listener: *std.net.Server) void {
    while (true) {
        const connection = listener.accept() catch return;
        const thread = std.Thread.spawn(.{}, handleConnection, .{ app, connection }) catch {
            connection.stream.close();
            continue;
        };
        thread.detach();
    }
}
