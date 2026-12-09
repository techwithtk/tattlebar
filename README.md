<div align="center">

<img src="docs/icon.png" width="128" alt="TattleBar icon">

# TattleBar

**See where your AI coding agent sends your data.**

A macOS menu-bar app that shows every host Claude Code, Codex CLI or any command talks to.<br>
Per agent, live, with byte counts. Without decrypting anything.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-blue)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-6-orange)](Package.swift)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![TLS](https://img.shields.io/badge/TLS-never%20decrypted-6f42c1)](#privacy)
[![Local only](https://img.shields.io/badge/listens%20on-127.0.0.1%20only-555)](#privacy)

[Install](#install) · [Features](#features) · [How it works](#how-it-works) · [Limits](#limits) · [FAQ](#faq)

<br>

<img src="docs/demo.gif" width="460" alt="TattleBar replaying a recorded session: Claude Code, Codex CLI, git and curl, each with its hosts and byte counts">

</div>

---

I asked Claude Code for a **one-word reply**. TattleBar counted **9 connections to 2 hosts, and 2.8 MB sent**.

One of the two hosts was a Datadog log intake. Anthropic documents it as optional telemetry, and documents how to turn it off. Most people never look. TattleBar makes it something you can see.

<sub>Claude Code 2.1.337, one `claude -p` call, recorded on 2026-12-08. The full receipt is [here](docs/receipt.md). How every number on this page was checked: [VERIFICATION.md](VERIFICATION.md).</sub>

## Install

Needs macOS 14+ and a Swift 6 toolchain (Xcode, or `xcode-select --install`).

```bash
git clone https://github.com/techwithtk/tattlebar.git
cd tattlebar && ./scripts/demo.sh
```

`demo.sh` builds the app (about 40 s the first time on Apple silicon), starts it, runs `curl`, `claude doctor` and `codex doctor` through it when they are installed, and opens the TattleBar window. It sends no prompt, so it spends no tokens.

Then watch a real session:

```bash
build/TattleBar.app/Contents/MacOS/tattle run claude
```

Swap `claude` for anything: `tattle run codex`, `tattle run npm install`, `tattle run git pull`.

## Features

<p align="center">
  <img src="docs/panel.png" width="400" alt="TattleBar panel: agents, hosts, byte counts and badges">
  <img src="docs/receipt.png" width="400" alt="Session receipt: Claude Code, 5 s, 2 hosts, 2.8 MB sent">
</p>

### 🛰 Live, per agent
Every connection appears as it happens, grouped by agent, then by host: bytes up, bytes down, connection count, last seen, and an activity timeline. Switch between the latest run and all time.

### 🏷 Every host labelled, with a source
`TELEMETRY`, `ERROR REPORTS`, `MODEL API`, `SIGN-IN`, `UPDATES`. Each badge comes from [`data/known-hosts.json`](data/known-hosts.json), and each entry links the vendor's own documentation. A host that was only observed never gets a telemetry badge. A test enforces this.

### 🧾 Session receipts
One click turns a session into a shareable image and a markdown receipt ([example](docs/receipt.md)), built only from what was recorded.

### 🚫 One-click block
Block a host and the proxy refuses it with `403`. Nothing is blocked until you click. The panel warns first, because blocking can break the agent.

### 🪟 Menu bar or window
Click the icon in the menu bar, open the app like any other, or run `tattle show`. The window works even when macOS hides the menu-bar icon.

## How it works

```text
  tattle run claude
        │  starts claude with HTTPS_PROXY=127.0.0.1:<its own port>
        ▼
  ┌──────────────┐  CONNECT api.anthropic.com:443   ┌───────────────────┐
  │  Claude Code │ ───────────────────────────────▶ │ TattleBar (local) │ ──▶ the internet
  └──────────────┘    encrypted bytes, untouched    └───────────────────┘
                                                      records: host, port,
                                                      bytes each way, time
```

1. TattleBar runs an HTTP proxy on `127.0.0.1`. It handles `CONNECT` tunnels and plain HTTP.
2. `tattle run <command>` gives that one command its own port and starts it with `HTTPS_PROXY`, `HTTP_PROXY` and `ALL_PROXY` pointing there. The port tells TattleBar which agent the traffic belongs to.
3. For each connection it records the host, port, bytes each way, start and duration, then passes the bytes through untouched.

No certificate, no root, no network extension, no entitlement. TLS stays end to end between your agent and the server.

## What honours the proxy

Tested on macOS 27.2.1, Apple silicon, 2026-12-08. Full output in [VERIFICATION.md](VERIFICATION.md).

| Tool | Version | Result |
|---|---|---|
| Claude Code | 2.1.337 | ✅ Recorded. `claude doctor`: 3 hosts. One `claude -p` prompt: 2 hosts, 9 connections. |
| Codex CLI | 0.149.1 | ✅ Recorded. `codex doctor --summary`: 3 hosts, including its WebSocket check. |
| Gemini CLI | 0.31.0 | ⚠️ Not verified. The commands tried made no network requests, and no prompt was run. |
| Cursor CLI, aider, opencode | | ❔ Not tested yet. |
| git · curl · npm · Python `urllib` | 2.53.0 · 8.7.1 · 11.10.1 · 3.15.2 | ✅ Recorded. |
| Node.js `fetch` | 25.7.0 | ✅ Recorded, because `tattle run` sets `NODE_USE_ENV_PROXY=1`. Without it, the request went out and nothing was recorded. |

## Privacy

TattleBar is built so you do not have to trust it.

- **Never decrypts.** It sees host names and byte counts, never content.
- **Never touches your system.** No system proxy change, no `networksetup`, no shell profile edits. The proxy variables exist only inside the process `tattle run` starts.
- **Never phones home.** It listens on `127.0.0.1` only and opens no connection of its own.
- **Never writes outside two folders:** this repo and `~/Library/Application Support/TattleBar/`.

To remove it: quit TattleBar, delete this folder, delete `~/Library/Application Support/TattleBar/`.

## Limits

It is a meter, not a firewall. Read these before trusting the list.

1. **It only sees traffic that honours `HTTPS_PROXY`.** A process that ignores the proxy variables is invisible. An empty list is not proof of silence.
2. **Where and how much, never what.** It cannot tell you what was in a request.
3. **One host can do several jobs.** Anthropic's documentation says `api.anthropic.com` carries model requests, feature-flag fetches and telemetry events. TattleBar cannot split them.
4. **Byte counts are encrypted bytes on the wire**, TLS handshakes included, so they are larger than the payload.
5. **No UDP.** An HTTP proxy never sees QUIC / HTTP/3 or DNS.
6. **A block only covers the proxy.** A process that skips the proxy skips the block.
7. **Quit TattleBar mid-session and that agent loses its network**, because it still points at the proxy. Start TattleBar again and it reopens the same ports.

## FAQ

<details>
<summary><b>Does it read my prompts or code?</b></summary>
<br>
No. It never decrypts TLS. It records host names, ports, byte counts and times.
</details>

<details>
<summary><b>Why not Little Snitch or LuLu?</b></summary>
<br>
They are firewalls that run as a macOS network extension you approve. TattleBar needs no extension and no admin rights, and it groups traffic by the command you started with <code>tattle run</code>, with a label and a documented source for known hosts. Use a firewall when you want to enforce rules system-wide.
</details>

<details>
<summary><b>Why not mitmproxy, Charles or Proxyman?</b></summary>
<br>
They show request contents by decrypting HTTPS, which means trusting a root certificate they create. TattleBar never decrypts. Use them when you need the content; use TattleBar when you want to know where your data goes without opening it.
</details>

<details>
<summary><b>The menu-bar icon is missing.</b></summary>
<br>
macOS hides menu-bar icons that do not fit, which happens fast next to a notch. Open the app or run <code>tattle show</code>: the window does not need the icon.
</details>

<details>
<summary><b>Is there a download?</b></summary>
<br>
Not yet. The app is not notarized, so for now you build it yourself with <code>./scripts/build-app.sh --open</code>.
</details>

## Commands

```text
tattle run [--label NAME] <command> [args...]   run a command through the proxy
tattle show                                     open the TattleBar window
tattle status [--all] [--json]                  what has been recorded
tattle receipt [--session ID | --agent NAME]    markdown receipt for a session
tattle block HOST | unblock HOST | blocked      manage refused hosts
tattle env [--label NAME]                       print the variables, to export by hand
tattle serve [--port N]                         the proxy without the menu-bar app
```

`tattle` lives inside the app at `build/TattleBar.app/Contents/MacOS/tattle`. `tattle run` starts the app in the background if it is not running.

## Requirements

- macOS 14 or later. Tested on macOS 27.2.1, Apple silicon.
- Swift 6 toolchain: Xcode, or the Command Line Tools.
- No other dependencies. The core library uses only Apple frameworks.

## Build and test

```bash
./scripts/build-app.sh --open     # build/TattleBar.app, ad-hoc signed
./scripts/test.sh                 # 54 unit and end-to-end tests
./scripts/integration-test.sh     # 26 checks with real curl requests
./scripts/window-check.sh         # 8 checks: the window and the menu-bar dropdown, on screen
```

`./scripts/make-demo.sh` redraws every picture on this page from [`docs/demo-session`](docs/demo-session), or from your own data. The GIF is a replay drawn by the app's own views, not a screen recording.

## Contributing

The most useful contribution is a host. [`data/known-hosts.json`](data/known-hosts.json) has 20 entries today: 18 from Claude Code's [network access requirements](https://code.claude.com/docs/en/network-config#network-access-requirements) and 2 observed from Codex CLI. Send a pull request with:

1. the host or pattern
2. what it is
3. a link to the vendor's own documentation, or the date and tool version you saw it with

No source, no badge. Design choices are in [DECISIONS.md](DECISIONS.md).

## License

[MIT](LICENSE)
