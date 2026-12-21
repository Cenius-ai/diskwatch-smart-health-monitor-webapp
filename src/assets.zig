//! Re-export of the embedded front-end manifest for the src/ modules.

const manifest = @import("assets_manifest");

pub const Asset = manifest.Asset;
pub const assets = manifest.assets;
pub const find = manifest.find;

pub const login_html = manifest.login_html;
pub const index_html = manifest.index_html;
pub const drive_html = manifest.drive_html;
pub const not_found_html = manifest.not_found_html;
pub const favicon_svg = manifest.favicon_svg;

test "every embedded asset has a body" {
    for (assets) |asset| {
        try @import("std").testing.expect(asset.body.len > 0);
        try @import("std").testing.expect(asset.path.len > 0);
    }
}
