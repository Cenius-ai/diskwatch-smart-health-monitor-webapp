//! Page routes.
//!
//! Public surface is exactly: GET /login, POST /api/login and /static/*.
//! Every other page route — including `/` and any unknown path — redirects an
//! unauthenticated request to /login?next=<original path>. The redirect carries
//! a small HTML document (a link to the sign-in card) so a client that ignores
//! the Location header still gets a readable page rather than an empty body.

const std = @import("std");
const ctxmod = @import("ctx.zig");
const assets = @import("assets.zig");

const Ctx = ctxmod.Ctx;

/// Body of the 303 the auth gate returns. Static on purpose: nothing from the
/// request is interpolated, so there is nothing to escape and nothing to leak.
const sign_in_required_html =
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" ++
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" ++
    "<title>Sign in · Diskwatch SMART Health Monitor</title>" ++
    "<link rel=\"icon\" type=\"image/svg+xml\" href=\"/static/favicon.svg\">" ++
    "<link rel=\"stylesheet\" href=\"/static/app.css\"></head>" ++
    "<body class=\"page-login\"><main id=\"main\" class=\"login-wrap\">" ++
    "<section class=\"panel login-card\">" ++
    "<p class=\"eyebrow\">── admin access</p>" ++
    "<h1 class=\"login-title\">Sign in required</h1>" ++
    "<p class=\"login-lede\">Diskwatch SMART Health Monitor shows drive health to a signed-in operator only.</p>" ++
    "<a class=\"btn btn-primary btn-block\" href=\"/login\">Continue to sign in</a>" ++
    "</section></main></body></html>";

pub fn servePage(c: *Ctx) void {
    if (std.mem.eql(u8, c.path, "/login")) {
        if (c.session != null) return c.redirect("/");
        return c.html(.ok, assets.login_html);
    }

    if (c.session == null) return redirectToLogin(c);

    if (std.mem.eql(u8, c.path, "/")) return c.html(.ok, assets.index_html);

    // The create form lives on the overview as a modal; /drives/new is the
    // same screen with the dialog already open (see public/overview.js).
    if (std.mem.eql(u8, c.path, "/drives/new")) return c.html(.ok, assets.index_html);

    if (std.mem.startsWith(u8, c.path, "/drives/")) {
        const id = c.path["/drives/".len..];
        if (id.len > 0 and std.mem.indexOfScalar(u8, id, '/') == null) {
            return c.html(.ok, assets.drive_html);
        }
    }

    c.html(.not_found, assets.not_found_html);
}

fn redirectToLogin(c: *Ctx) void {
    const target = std.fmt.allocPrint(c.arena, "/login?next={s}", .{c.path}) catch |err|
        return c.serverError("building login redirect", err);
    c.send(.see_other, "text/html; charset=utf-8", sign_in_required_html, &.{
        .{ .name = "location", .value = target },
    });
}

pub fn serveAsset(c: *Ctx) void {
    const asset = assets.find(c.path) orelse {
        c.send(.not_found, "text/plain; charset=utf-8", "not found\n", &.{});
        return;
    };
    c.send(.ok, asset.content_type, asset.body, &.{});
}

pub fn serveFavicon(c: *Ctx) void {
    c.send(.ok, "image/svg+xml", assets.favicon_svg, &.{});
}
