# Diskwatch SMART Health Monitor — complete Full-stack app monitoring dashboard example app

Diskwatch is a self-hosted, single-binary disk-health monitor written in Zig on top of std.http.Server: one shared admin login, a drives overview that grades every disk as Passing, Warning or Failing from its SMART at…. That's **Diskwatch SMART Health Monitor** — a Apache-2.0-licensed, open-source monitoring dashboard in Full-stack app you can self-host and modify freely. Fork Diskwatch SMART Health Monitor, run it, or [remix it on cenius.ai](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp) for a custom Diskwatch SMART Health Monitor build with full rebrand rights.


[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE) ![Stack](https://img.shields.io/badge/Stack-Full--stack%20app-3b82f6) [![Built with cenius.ai](https://img.shields.io/badge/Built%20with-cenius.ai-8b5cf6)](https://cenius.ai)

[![Open in cenius.ai](https://img.shields.io/badge/▶%20Open%20%26%20edit%20in-cenius.ai-8b5cf6?style=for-the-badge)](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp)

> **▶ [Open & edit in cenius.ai](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp)** — one click to an editable workspace: describe changes in plain English, get an instant preview, one-click deploy and host. Modifications made on the platform come with full rebrand & relicense rights.

_Local clone? See [Quick start](#quick-start) below. cenius.ai is the zero-setup path._

## Demo

![Diskwatch SMART Health Monitor — monitoring dashboard](.github/media/poster.png)

![Diskwatch SMART Health Monitor demo — monitoring dashboard built with Full-stack app](.github/media/hero_flagship.gif)

📽 **[Watch the walkthrough](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp)** — plays on cenius.ai · [MP4 file](.github/media/demo.mp4)

## Screenshots

<img src=".github/media/shot-1.png" width="32%" alt="Diskwatch SMART Health Monitor monitoring dashboard screenshot 1"/> <img src=".github/media/shot-2.png" width="32%" alt="Diskwatch SMART Health Monitor monitoring dashboard screenshot 2"/> <img src=".github/media/shot-3.png" width="32%" alt="Diskwatch SMART Health Monitor monitoring dashboard screenshot 3"/>

## Quick start

```bash
./install.sh   # installs dependencies + seeds demo data
```

See [`INSTALL.md`](INSTALL.md) for full setup and usage instructions.

## Usage guide

### Overview

This is **Diskwatch SMART Health Monitor** — an importable library / package. This document covers the surface area you can use, with copy-pasteable examples for each entry point. For setup, see `INSTALL.md`.

### Quickstart

```
## See the source files listed above for the public API surface.
```

### Public API

_No public symbols were auto-extracted; see the source directly._

#### Import examples

```
## See the source files listed above for the public API surface.
```

### Worked example

1. Install: `pip install this-package` (Python) / `npm install this-package` (Node) — see the Import examples section above for the right command for your language.
2. Import + call the public surface in your own code.
3. Run your test suite to verify the integration before shipping.

### Reference

#### Entry points

_No explicit entry points declared in this project's manifests._

### Next steps

- Read [INSTALL.md](./INSTALL.md) if anything in the Quickstart didn't work.
- Inspect `.env.example` for the full list of environment variables this project understands.
- See [README.md](./README.md) for the architecture diagram + feature list.

_Full guide: [`USAGE.md`](USAGE.md)_

## Features

- Single shared admin login
- Drives overview (dashboard) with fleet health summary
- Health verdict engine (Passing / Warning / Failing)
- SMART attribute and threshold table per drive
- Temperature history per drive
- Drive inventory CRUD
- Documented JSON SMART ingestion endpoint
- Editable attribute thresholds

## Architecture

Folder layout: `data/`, `public/`, `scripts/`, `src/`, `zig-out/`. One command (`./install.sh`) covers dependency setup and demo-data seeding. Built in Full-stack app (53 files). Installation walkthrough: [`INSTALL.md`](INSTALL.md).

## FAQ

### What's the quickest way to self-host Diskwatch SMART Health Monitor?

`git clone` + `./install.sh` gets you a running instance — the install script provisions dependencies and demo data. Full steps live in [`INSTALL.md`](INSTALL.md); nothing external is needed to try it.

### Is white-labeling Diskwatch SMART Health Monitor allowed?

Yes — and the easiest way is [remixing it on cenius.ai](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp): modifications made on the platform come with full rebrand and relicense rights over your derivative.

### Is there a no-code way to modify Diskwatch SMART Health Monitor?

Open it on [cenius.ai](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp) and describe the changes you want in plain English — the platform modifies the app and gives you a new, downloadable build.

### What is Diskwatch SMART Health Monitor built with?

Powered by Full-stack app. This repo is the real thing — full source, seed data, and all — ready to clone and start up. Highlights include health verdict engine (Passing / Warning / Failing).

### Can I build a business on Diskwatch SMART Health Monitor?

Yes. The code is Apache-2.0-licensed — use it, modify it, and ship it commercially. See [LICENSE](LICENSE).

## License & rebranding

Released under the [Apache License 2.0](LICENSE) (© 2026 Cenius AI) — free for personal and commercial use. The Cenius name/logo are trademarks (see NOTICE).

**Need a customized version?** [Remix this app on cenius.ai](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp) — modifications made on the platform come with **full rebrand & relicense rights** over your derivative.

## Built with cenius.ai

This entire application — code, design, seeded demo data — was generated on **[cenius.ai](https://cenius.ai)** from a plain-English description.

- 🚀 [Build your own app on cenius.ai](https://cenius.ai)
- 🎛️ [Remix Diskwatch SMART Health Monitor on the marketplace](https://cenius.ai/marketplace/p/diskwatch-smart-health-monitor?ref=gh&utm_campaign=diskwatch-smart-health-monitor-webapp) — open it in a workspace, prompt for changes, and ship your own version.

More open-source apps: [the Cenius-ai catalog](https://github.com/Cenius-ai) · [showcase index](https://github.com/Cenius-ai/showcase)
