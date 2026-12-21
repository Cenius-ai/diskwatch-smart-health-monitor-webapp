//! Diskwatch SMART Health Monitor — a single-binary, self-hosted disk health
//! dashboard. Zig std.http server + embedded UI + one JSON document store.

const std = @import("std");
const ctxmod = @import("ctx.zig");
const server_mod = @import("server.zig");
const store_mod = @import("store.zig");
const seed = @import("seed.zig");

const default_port: u16 = 8080;
const default_data_file = "data/db.json";

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa_state.deinit();
    const gpa = gpa_state.allocator();

    const port = readPort(gpa);
    const data_file = readDataFile(gpa);
    defer gpa.free(@constCast(data_file));

    ignoreSigpipe();

    const store = try store_mod.Store.open(gpa, data_file);
    defer store.deinit();

    const env_secret = std.process.getEnvVarOwned(gpa, "DISKWATCH_SESSION_SECRET") catch null;
    defer if (env_secret) |value| gpa.free(value);
    try store.applySigningSecret(env_secret);

    try seed.ensureSeed(store);

    // `diskwatch --seed` seeds (idempotently) and exits before binding the port,
    // so install/seed phases never hold the HTTP port.
    if (wantsSeedOnly(gpa)) {
        std.debug.print("diskwatch: seeded {s} ({d} drives, {d} users) and exiting\n", .{
            data_file, store.driveCount(), store.users.items.len,
        });
        return;
    }

    var app = ctxmod.App{ .gpa = gpa, .store = store };

    const address = try std.net.Address.parseIp("0.0.0.0", port);
    var listener = try address.listen(.{ .reuse_address = true });
    defer listener.deinit();

    std.debug.print("diskwatch: listening on http://0.0.0.0:{d} (data file: {s}, {d} drives)\n", .{
        port, data_file, store.driveCount(),
    });

    while (true) {
        const connection = listener.accept() catch |err| {
            std.log.err("accept failed: {s}", .{@errorName(err)});
            continue;
        };
        const thread = std.Thread.spawn(.{}, server_mod.handleConnection, .{ &app, connection }) catch |err| {
            std.log.err("could not spawn connection thread: {s}", .{@errorName(err)});
            connection.stream.close();
            continue;
        };
        thread.detach();
    }
}

fn wantsSeedOnly(gpa: std.mem.Allocator) bool {
    const args = std.process.argsAlloc(gpa) catch return false;
    defer std.process.argsFree(gpa, args);
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--seed")) return true;
    }
    return false;
}

fn readPort(gpa: std.mem.Allocator) u16 {
    const raw = std.process.getEnvVarOwned(gpa, "PORT") catch return default_port;
    defer gpa.free(raw);
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (trimmed.len == 0) return default_port;
    return std.fmt.parseInt(u16, trimmed, 10) catch default_port;
}

fn readDataFile(gpa: std.mem.Allocator) []const u8 {
    const raw = std.process.getEnvVarOwned(gpa, "DISKWATCH_DATA_FILE") catch return gpa.dupe(u8, default_data_file) catch unreachable;
    defer gpa.free(raw);
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (trimmed.len == 0) return gpa.dupe(u8, default_data_file) catch unreachable;
    return gpa.dupe(u8, trimmed) catch unreachable;
}

/// A client that walks away mid-response must not kill the server.
fn ignoreSigpipe() void {
    if (@import("builtin").os.tag == .linux) {
        const act = std.posix.Sigaction{
            .handler = .{ .handler = std.posix.SIG.IGN },
            .mask = std.posix.empty_sigset,
            .flags = 0,
        };
        std.posix.sigaction(std.posix.SIG.PIPE, &act, null) catch |err| {
            std.log.warn("could not ignore SIGPIPE: {s}", .{@errorName(err)});
        };
    }
}

// ------------------------------------------------------------------- tests

test {
    _ = @import("timeutil.zig");
    _ = @import("models.zig");
    _ = @import("auth.zig");
    _ = @import("smart.zig");
    _ = @import("verdict.zig");
    _ = @import("store.zig");
    _ = @import("seed.zig");
    _ = @import("api.zig");
    _ = @import("assets.zig");
    _ = @import("pages.zig");
    _ = @import("ctx.zig");
    _ = @import("server.zig");
    _ = @import("http_e2e.zig");
}
