# Installing Diskwatch

Diskwatch is one Zig binary plus one JSON file. There is no database server, no
Node toolchain and no network access required at build or run time.

## Prerequisites

| Requirement | Version | Notes                                                             |
| ----------- | ------- | ----------------------------------------------------------------- |
| Zig         | 0.13.0+ | The only toolchain. `zig version` must print `0.13.0` or newer.   |
| Linux/macOS | any     | Runs on x86_64/aarch64; Windows works via WSL.                     |
| Disk        | ~10 MB  | Binary (~2 MB) + `data/db.json` (~200 KB with seeded history).     |

Nothing else is installed. `install.sh` never uses `sudo`, `apt`, `brew` or any
system package manager.

## 1. Install and seed

```sh
cd diskwatch
sh install.sh
```

That runs, in order:

1. `zig build` — compiles `zig-out/bin/diskwatch` (UI assets embedded).
2. `./zig-out/bin/diskwatch --seed` — creates `data/db.json` if missing, seeds
   the two demo accounts and four drives with nine SMART attributes and 14 days
   of hourly temperatures, then **exits** (it never binds the HTTP port).

The seed is idempotent: drives are matched by serial, accounts by email, so
running `install.sh` again is safe and will not duplicate or overwrite data.

## 2. Run in dev (or production)

```sh
sh start.sh                  # foreground, PORT defaults to 8080
# or
./zig-out/bin/diskwatch      # same thing without the wrapper
PORT=9000 ./zig-out/bin/diskwatch
```

The server always binds `0.0.0.0` and prints the address it is listening on:

```
diskwatch: listening on http://0.0.0.0:8080 (data file: data/db.json, 4 drives)
```

Open <http://localhost:8080> and sign in with `cenius@cenius.ai` / `cenius`.

## 3. Verify

```sh
zig build test               # 32 unit + integration tests
curl -s localhost:8080/health   # -> ok
sh scripts/smoke.sh          # end-to-end walkthrough against a running instance
```

## Configuration

All variables are optional; the defaults produce a working, seeded app.

| Variable                   | Default        | Notes                                            |
| -------------------------- | -------------- | ------------------------------------------------ |
| `PORT`                     | `8080`         | HTTP port.                                       |
| `DISKWATCH_DATA_FILE`      | `data/db.json` | JSON document path; relative to the working dir. |
| `DISKWATCH_SESSION_SECRET` | *(generated)*  | Overrides the persisted cookie-signing secret.   |

```sh
cp .env.example .env     # optional; the app never requires .env
```

## Data directory

`data/db.json` must be writable by the process; the app creates the directory on
first boot. Reset to a fresh demo state with:

```sh
rm -rf data && ./zig-out/bin/diskwatch --seed
```

## Troubleshooting

| Symptom                                  | Fix                                                                                       |
| ---------------------------------------- | ----------------------------------------------------------------------------------------- |
| `MISSING TOOLCHAIN: zig`                 | Install Zig 0.13.0+ and put it on `PATH` (`zig version`).                                   |
| `error: Address already in use`           | Another instance is running, or `PORT` is taken. Set `PORT=8081` and retry.                 |
| Login bounces back to `/login`            | The data file may be from a different instance. `rm -rf data` and re-run `install.sh`.      |
| `unable to open database file`-style error | The working directory is not writable. Run from the project root, or point `DISKWATCH_DATA_FILE` at a writable path. |
| Empty dashboard                           | The seed did not run: `./zig-out/bin/diskwatch --seed`.                                     |

## Uninstall

Delete the directory. There are no services, cron entries, system users or
registry keys — the binary and `data/db.json` are the whole installation.
