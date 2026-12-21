#!/usr/bin/env bash
# Foreground start for the preview/buyer. Builds once if the binary is missing,
# then hands the process to the server so the supervisor keeps it alive.
set -eu
cd "$(dirname "$0")"

if [ ! -x zig-out/bin/diskwatch ]; then
  echo "diskwatch: binary missing, building"
  zig build
fi

export PORT="${PORT:-8080}"
exec ./zig-out/bin/diskwatch
