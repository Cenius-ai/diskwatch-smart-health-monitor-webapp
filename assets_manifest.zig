//! Compile-time manifest of the front end. Lives at the project root so
//! @embedFile can reach public/ (Zig only embeds files inside the package
//! root). Every asset is baked into the binary: no files are needed on disk
//! next to the executable and nothing is fetched from the network.

const std = @import("std");

pub const Asset = struct {
    path: []const u8,
    body: []const u8,
    content_type: []const u8,
};

pub const app_css = @embedFile("public/app.css");
pub const util_js = @embedFile("public/util.js");
pub const login_js = @embedFile("public/login.js");
pub const overview_js = @embedFile("public/overview.js");
pub const drive_js = @embedFile("public/drive.js");
pub const chart_js = @embedFile("public/chart.js");

pub const login_html = @embedFile("public/login.html");
pub const index_html = @embedFile("public/index.html");
pub const drive_html = @embedFile("public/drive.html");
pub const not_found_html = @embedFile("public/not_found.html");
pub const shell_js = @embedFile("public/shell.js");
pub const favicon_svg = @embedFile("public/favicon.svg");

pub const assets = [_]Asset{
    .{ .path = "/static/app.css", .body = app_css, .content_type = "text/css; charset=utf-8" },
    .{ .path = "/static/util.js", .body = util_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/login.js", .body = login_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/overview.js", .body = overview_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/drive.js", .body = drive_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/chart.js", .body = chart_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/shell.js", .body = shell_js, .content_type = "application/javascript; charset=utf-8" },
    .{ .path = "/static/favicon.svg", .body = favicon_svg, .content_type = "image/svg+xml" },
};

pub fn find(path: []const u8) ?Asset {
    for (assets) |asset| {
        if (std.mem.eql(u8, asset.path, path)) return asset;
    }
    return null;
}
