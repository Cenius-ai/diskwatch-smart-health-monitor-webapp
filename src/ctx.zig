//! Request context, response helpers and the per-connection HTTP loop.

const std = @import("std");
const store_mod = @import("store.zig");
const auth = @import("auth.zig");
const timeutil = @import("timeutil.zig");

pub const App = struct {
    gpa: std.mem.Allocator,
    store: *store_mod.Store,
};

pub const csp = "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'";
const clear_cookie = "dw_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0";

pub const Ctx = struct {
    app: *App,
    req: *std.http.Server.Request,
    arena: std.mem.Allocator,
    method: std.http.Method,
    path: []const u8,
    query: []const u8,
    session: ?auth.Session = null,
    stale_cookie: bool = false,
    responded: bool = false,

    pub fn header(self: *Ctx, name: []const u8) ?[]const u8 {
        var it = self.req.iterateHeaders();
        while (it.next()) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }

    pub fn loadSession(self: *Ctx) void {
        const cookie_header = self.header("cookie") orelse return;
        const token = auth.cookieFromHeader(cookie_header, auth.session_cookie) orelse return;
        const session = auth.verifySession(self.arena, self.app.store.signing_secret, token, timeutil.now()) catch {
            self.stale_cookie = true;
            return;
        };
        self.session = session;
    }

    pub fn readBody(self: *Ctx) ![]const u8 {
        const reader = try self.req.reader();
        return reader.readAllAlloc(self.arena, 1024 * 1024);
    }

    pub fn queryParam(self: *Ctx, name: []const u8) ?[]const u8 {
        var it = std.mem.splitScalar(u8, self.query, '&');
        while (it.next()) |pair| {
            const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
            if (std.mem.eql(u8, pair[0..eq], name)) return pair[eq + 1 ..];
        }
        return null;
    }

    /// Rejects cross-site state-changing requests: with SameSite=Strict cookies
    /// this is belt-and-braces, but a mismatched Origin is always a bug.
    pub fn originAllowed(self: *Ctx) bool {
        const origin = self.header("origin") orelse return true;
        const host = self.header("host") orelse return false;
        const scheme_end = std.mem.indexOf(u8, origin, "://") orelse return false;
        const origin_host = origin[scheme_end + 3 ..];
        return std.ascii.eqlIgnoreCase(origin_host, host);
    }

    pub fn clientKey(self: *Ctx) u64 {
        var buf: [80]u8 = undefined;
        const formatted = std.fmt.bufPrint(&buf, "{}", .{self.req.server.connection.address}) catch return 0;
        return std.hash.Wyhash.hash(0x51ed270b9e3779b9, formatted);
    }

    pub fn send(self: *Ctx, status: std.http.Status, content_type: []const u8, body: []const u8, extra: []const std.http.Header) void {
        if (self.responded) return;
        self.responded = true;

        var headers: [20]std.http.Header = undefined;
        var n: usize = 0;
        headers[n] = .{ .name = "content-type", .value = content_type };
        n += 1;
        headers[n] = .{ .name = "content-security-policy", .value = csp };
        n += 1;
        headers[n] = .{ .name = "x-content-type-options", .value = "nosniff" };
        n += 1;
        headers[n] = .{ .name = "x-frame-options", .value = "DENY" };
        n += 1;
        headers[n] = .{ .name = "referrer-policy", .value = "strict-origin-when-cross-origin" };
        n += 1;
        headers[n] = .{ .name = "cache-control", .value = "no-store" };
        n += 1;
        for (extra) |h| {
            if (n >= headers.len) break;
            headers[n] = h;
            n += 1;
        }
        if (self.stale_cookie and n < headers.len) {
            headers[n] = .{ .name = "set-cookie", .value = clear_cookie };
            n += 1;
        }

        self.req.respond(body, .{ .status = status, .extra_headers = headers[0..n] }) catch |err| {
            std.log.debug("response write failed: {s}", .{@errorName(err)});
        };
    }

    pub fn html(self: *Ctx, status: std.http.Status, body: []const u8) void {
        self.send(status, "text/html; charset=utf-8", body, &.{});
    }

    pub fn text(self: *Ctx, status: std.http.Status, content_type: []const u8, body: []const u8) void {
        self.send(status, content_type, body, &.{});
    }

    pub fn json(self: *Ctx, status: std.http.Status, value: anytype) void {
        self.jsonWithHeaders(status, value, &.{});
    }

    pub fn jsonWithHeaders(self: *Ctx, status: std.http.Status, value: anytype, extra: []const std.http.Header) void {
        const body = std.json.stringifyAlloc(self.arena, value, .{}) catch {
            self.serverError("failed to encode json response", error.JsonEncode);
            return;
        };
        self.send(status, "application/json; charset=utf-8", body, extra);
    }

    pub fn jsonRaw(self: *Ctx, status: std.http.Status, body: []const u8, extra: []const std.http.Header) void {
        self.send(status, "application/json; charset=utf-8", body, extra);
    }

    pub fn redirect(self: *Ctx, location: []const u8) void {
        const location_header = std.fmt.allocPrint(self.arena, "{s}", .{location}) catch {
            self.serverError("failed to build redirect", error.OutOfMemory);
            return;
        };
        self.send(.see_other, "text/plain; charset=utf-8", "", &.{
            .{ .name = "location", .value = location_header },
        });
    }

    pub fn serverError(self: *Ctx, what: []const u8, err: anyerror) void {
        std.log.err("{s}: {s}", .{ what, @errorName(err) });
        if (self.responded) return;
        self.json(.internal_server_error, struct { @"error": []const u8 }{ .@"error" = "internal" });
    }
};

