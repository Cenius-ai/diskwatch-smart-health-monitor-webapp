#!/usr/bin/env bash
# Diskwatch install: build the single binary, then seed data/db.json.
# Runs unprivileged, installs no system packages, never starts the server.
set -eu
cd "$(dirname "$0")"

if ! command -v zig >/dev/null 2>&1; then
  echo "MISSING TOOLCHAIN: zig 0.13.0 or newer must be on PATH (see INSTALL.md)." >&2
  exit 1
fi

ZIG_VERSION="$(zig version)"
echo "diskwatch: building with zig ${ZIG_VERSION}"
zig build

mkdir -p data
echo "diskwatch: seeding data/db.json (idempotent)"
./zig-out/bin/diskwatch --seed

echo "diskwatch: install complete."
echo "diskwatch: start with: ./zig-out/bin/diskwatch    (or: sh start.sh)"
