# Decisions

What was decided while building v0.1, and why. Dated 2026-12-08.

## 1. Name: TattleBar

| | |
|---|---|
| App | `TattleBar` |
| Command | `tattle` |
| Bundle id | `io.github.techwithtk.TattleBar` |
| Repository | `techwithtk/tattlebar` |

1. `gh search repos tattlebar` returned 0 repositories on 2026-12-08.
2. `tattle` alone is taken by unrelated repositories, so the app is not called that. The command keeps the short name because it is typed often.
3. Not checked: trademarks, the Mac App Store, Homebrew formula names, domain names.

Two adjacent projects turned up in the same search:

1. `HongguangLi/agenttap`: JavaScript, a tracing proxy and dashboard for the LLM traffic of coding agents. 3 stars on 2026-12-08.
2. `GeiserX/homebrew-agenttap`: a Homebrew tap described as "network-level AI agent observability". Its main repository did not resolve.

Neither was run or compared. This is a pointer, not a competitive analysis.

## 2. One change to the given design: a port per session, not a label in the proxy URL

The first design put the agent label in the user part of the proxy URL (`http://claude@127.0.0.1:PORT`), read from `Proxy-Authorization`, with a port per agent as the fallback where that fails. It fails for git, so the fallback became the default.

1. **What happened.** With the label in the URL, git's traffic was recorded as Unlabeled. A `GIT_CURL_VERBOSE` trace showed `CONNECT github.com:443` sent with no `Proxy-Authorization` header. libcurl, as git uses it, sends proxy credentials only after the proxy asks for them with a `407`.
2. **Why not answer with `407`.** A proxy that challenges every connection breaks every client that has no credentials to offer, and Java clients refuse Basic authentication for tunnels by default. An observer that breaks traffic is worse than one that mislabels it.
3. **What ships.** `tattle run` asks the app for a fresh loopback port, bound to that agent and session, and points the command at it. Attribution needs nothing from the client. Verified with git, curl, Node, Python, npm, Claude Code and Codex CLI.
4. **What is kept.** `tattle run --label-in-url` still does it the original way, on the main port. Traffic that arrives on the main port with no credentials is recorded as Unlabeled, never dropped.

Cost: one listening socket per running command, all on `127.0.0.1`. Session ports are saved, and reopened if the app restarts within 24 hours, so a running agent recovers.

## 3. Toolchain: Command Line Tools only

The machine has Swift 6.4.2 from the Command Line Tools and no Xcode. Everything is built for that.

1. Swift Package, no Xcode project. `scripts/build-app.sh` assembles the `.app` by hand and signs it ad hoc.
2. Tests use Swift Testing, because XCTest is not in the Command Line Tools. `swift test` needs an extra plugin path there, so `scripts/test.sh` adds it. With Xcode installed, plain `swift test` should work. That was not tried.
3. No SwiftPM resource bundle. `known-hosts.json` is copied into `Contents/Resources` by the build script, because `Bundle.module` does not survive a hand-assembled, signed app.
4. Language mode is Swift 5 under the Swift 6 compiler, to keep `Network.framework` callbacks simple. Moving to strict concurrency is later work.

## 4. Smaller choices

1. **`NODE_USE_ENV_PROXY=1` is set by default.** Node's built-in `fetch` ignores `HTTPS_PROXY` without it. Measured: with it, recorded; with `--no-node-env`, the request succeeded and nothing was recorded. Claude Code is a Node program, so this default matters.
2. **`NO_PROXY` gets `localhost,127.0.0.1,::1` added**, so an agent's own local servers are not routed through the proxy.
3. **An existing `HTTPS_PROXY` is replaced, not chained.** Behind a corporate proxy, `tattle run` will break the connection. Chaining is not built.
4. **The control API shares the proxy port.** Requests to `/__tattle/...` need a random token from `runtime.json` (mode 0600) and a loopback `Host` header, so a web page cannot reach it through the browser.
5. **Plain HTTP is forwarded one request per connection.** An `https://` URL sent without `CONNECT` gets `501`.
6. **Finished connections are appended to `connections.jsonl`.** Open ones are written when they close or when the app quits. A hard crash loses the open ones.
7. **The app keeps the newest 20,000 connections in memory.** The file is not trimmed.
8. **Byte counts are bytes on the wire**, counted as they are relayed. The proxy cannot see inside TLS, so it cannot report payload sizes.
9. **The timeline uses one-second buckets.**

## 5. Cut from v0.1

1. No app icon. The menu-bar item uses a system symbol.
2. No light theme. The panel is always dark.
3. No universal binary. The build is for the machine's own architecture.
4. No notarization and no downloadable build. Build from source only.
5. No start at login.
6. No SOCKS proxy. `ALL_PROXY` is set to the HTTP proxy URL.
7. No per-process attribution. Attribution is per `tattle run` session.
8. No rule sets or wildcards in the panel. Blocking is one exact host per click. Patterns such as `*.example.com` work from `tattle block`.
9. No screen recording for the demo. The animation is a replay drawn by the app's own views, because a real capture needs the screen-recording permission and none was requested.
10. No Gemini, Cursor or other vendor entries in the known-hosts list. No official page naming their hosts was found, and no traffic from them was observed.

## 6. Agents tested

| Agent | Installed | Tested with | Result |
|---|---|---|---|
| Claude Code 2.1.337 | yes | `claude doctor`; one `claude -p` prompt | Honours the proxy. 3 hosts for `doctor`, 2 hosts and 9 connections for the prompt. |
| Codex CLI 0.149.1 | yes | `codex doctor --summary` | Honours the proxy, including a WebSocket upgrade through the tunnel. 3 hosts. No prompt run. |
| Gemini CLI 0.31.0 | yes | `gemini --list-extensions`, `gemini mcp list` | Unknown. Neither command made a network request. No prompt run. |
| Cursor CLI | no | | Not tested. |
| aider, opencode, amp, goose | no | | Not tested. |

Only one request that spends tokens was allowed, and it went to Claude Code. That is why Codex and Gemini were not given a prompt. Output for every row is in VERIFICATION.md.

## 7. Known-hosts list: what counts as a source

1. `official-docs`: the page was fetched on the stated date and the host name is on it. 18 entries, all from Claude Code's network access requirements page.
2. `observed`: this tool recorded the host on the stated date. The entry gets the category `observed`, no purpose and no telemetry badge. 2 entries, both from Codex CLI.
3. Pages checked that named no default hosts, so produced no entries: OpenAI's Codex documentation (configuration, advanced configuration, authentication, security) and Gemini CLI's telemetry and privacy pages.
4. A test fails the build if an entry has no source, or if an observed entry claims a purpose.

## 8. A window when the app is opened (added 2026-12-09)

The first version was menu-bar only: no window, no Dock icon. On the first real run that failed. TattleBar was opened through Siri AI while it was already running (five reopen events in the system log), and nothing appeared, because the app had no window to show and ignored the event.

What changed:

1. Opening the app shows a window with the same panel: at launch when it is started by hand, and again every time it is opened while running.
2. `tattle run` starts the app with `--background`, so a command that starts it gets no window and keeps the focus.
3. `tattle show` opens the window from a terminal. It runs `open` on the app, nothing more.
4. `scripts/window-check.sh` checks all of that by asking the window server, not the app.

Why a window and not only a better icon: macOS decides whether a menu-bar icon is shown. On this Mac's built-in display the icon was placed off the left edge of the screen, the same as for a bare test app, which is consistent with macOS hiding items that do not fit next to the notch. An app whose only way in can be hidden by the system needs a second way in.

Considered and not done:

1. **A Dock icon while the window is open.** It would make the window harder to lose. It also needs an app icon, which v0.1 does not have.
2. **Replacing SwiftUI's `MenuBarExtra` with a hand-built status item.** Not needed. A real click later the same day showed that the click arrives and the dropdown opens. What was wrong was its height, and that was in this project's own view (next point).

Later the same day, the dropdown's height. The first real click on the menu-bar icon opened a dropdown 93 points high: title and footer, no list. The list was a scroll view, which accepts any height down to zero, and macOS 27 opened the dropdown at the smallest height its content accepts. The panel now has exactly one height outside a window: its content's, with the list capped at 560 points. Check 5 of `scripts/window-check.sh` asks the app for the height the dropdown wants and the smallest it accepts, and requires them to be equal. That check runs off-screen, because a script cannot click a menu-bar icon on macOS 27. The real click was repeated once by hand on the fixed build (VERIFICATION.md, section 3).

