# Verification

Everything below was run on 2026-12-08 on one machine, except "The one-command demo", "Opening the app shows a window", "The Receipt button, pressed by the author" and "The dropdown under the menu-bar icon" in section 3, from 2026-12-09. Output is pasted, not retyped.
Five kinds of edit were made to the pasted text, and nowhere else:

1. The macOS user name in paths is replaced with `~` or `<user>`.
2. In section 3, most lines printed by `claude doctor` and `codex doctor` themselves are left out, because they describe this machine and not TattleBar. Each cut is marked with the number of lines removed. Every line TattleBar printed is kept.
3. One account warning that `claude` printed before its answer is left out of the prompt run, marked the same way.
4. In section 1, the timing at the end of each test line ("after 0.081 seconds") is cut, and the lines are grouped: tests, then suites, then the total.
5. From the system log, only the lines that name the event are shown. Each is complete.

| | |
|---|---|
| Machine | Apple silicon (`arm64`), macOS 27.2.1 (26B131) |
| Toolchain | Apple Swift 6.4.2, Command Line Tools only, no Xcode |
| Token-spending requests made | **1**: one `claude -p` call asking for a one-word reply, on the `haiku` model |

## Run it again yourself

```bash
./scripts/test.sh
```

```bash
./scripts/integration-test.sh
```

```bash
./scripts/window-check.sh
```

```bash
./scripts/demo.sh
```

```bash
./scripts/make-demo.sh
```

## 1. Unit tests for the core

`./scripts/test.sh` runs `swift test`. It covers `CONNECT` and request parsing, label attribution, byte accounting, the block rule and persistence, plus end-to-end tests that drive the proxy with `curl -x` against a local origin server.

```text
$ ./scripts/test.sh
✔ Test "an incomplete head returns nil until the blank line arrives" passed
✔ Test "host is lowercased and a trailing dot is dropped" passed
✔ Test "bytes after the head are not consumed" passed
✔ Test "absolute-form http requests give host, port and path" passed
✔ Test "CONNECT host:port is parsed into a tunnel target" passed
✔ Test "bracketed IPv6 targets are accepted" passed
✔ Test "a sliced buffer with a non-zero start index parses the same" passed
✔ Test "origin-form requests are for the proxy itself" passed
✔ Test "https without CONNECT is refused: the proxy never terminates TLS" passed
✔ Test "CONNECT without a port, with a bad port, or with a bad host is rejected" passed
✔ Test "no header, a wrong scheme or broken base64 falls back to unlabeled" passed
✔ Test "the most specific pattern wins" passed
✔ Test "garbage and oversized heads are rejected" passed
✔ Test "plain-HTTP requests are rewritten for the origin and the label never leaves the machine" passed
✔ Test "the scheme name is not case sensitive" passed
✔ Test "bytes up and down are added to the right connection" passed
✔ Test "a label without a session works" passed
✔ Test "the shipped data file loads" passed
✔ Test "known agents get a display name, unknown labels are shown as they are" passed
✔ Test "every entry has a source: an official page, or an observation with a date" passed
✔ Test "block and unblock change the answer and fire the callback" passed
✔ Test "label and session come from the proxy URL's user and password" passed
✔ Test "a recorded connection can be replayed to any earlier moment" passed
✔ Test "labels are sanitised before they reach the UI or the disk" passed
✔ Test "bytes in the same second share a sample; later bytes get a new one" passed
✔ Test "a per-agent listener labels everything on its port" passed
✔ Test "blocked and failed attempts are counted apart from real connections" passed
✔ Test "latest scope shows only the newest launch; all scope adds launches up" passed
✔ Test "exact hosts and wildcards" passed
✔ Test "byte and duration formatting" passed
✔ Test "closing sets the end time and outcome once; later bytes and closes are ignored" passed
✔ Test "summaries group by agent, then host, with totals" passed
✔ Test "nothing is blocked by default" passed
✔ Test "the receipt contains only recorded numbers" passed
✔ Test "clear forgets finished connections in memory and on disk" passed
✔ Test "stale session ports (older than a day) are not restored" passed
✔ Test "a torn last line is skipped, not fatal" passed
✔ Test "runtime info round trip and removal" passed
✔ Test "history is loaded from disk on start" passed
✔ Test "the per-agent port fallback labels traffic that carries no label" passed
✔ Test "blocking a host drops tunnels that are already open to it" passed
✔ Test "block rules survive a restart" passed
✔ Test "finished connections are written as JSON lines and read back identical" passed
✔ Test "start writes runtime.json, the control client finds it, stop removes it" passed
✔ Test "files are private to the user" passed
✔ Test "a CONNECT tunnel records host, label, session and byte counts" passed
✔ Test "without a label the traffic is recorded as unlabeled" passed
✔ Test "the proxy listens on loopback only" passed
✔ Test "a plain-HTTP request is forwarded, counted, and stripped of the label" passed
✔ Test "control API: ping is open, everything else needs the token and a loopback Host" passed
✔ Test "session ports come back after a restart, so running agents recover" passed
✔ Test "a session port attributes traffic that carries no label at all, then closes" passed
✔ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" passed
✔ Test "an unreachable host gives 502 and is recorded as failed" passed
✔ Suite "CONNECT and request parsing" passed
✔ Suite "Label attribution" passed
✔ Suite "Known-hosts data file" passed
✔ Suite "Byte accounting" passed
✔ Suite "Receipt" passed
✔ Suite "Block rules" passed
✔ Suite "Persistence" passed
✔ Suite "Runtime: per-session ports and the runtime file" passed
✔ Suite "Proxy, end to end with curl -x" passed
◇ Test run started.
✔ Test run with 54 tests in 9 suites passed
```

### Do the tests fail when the code is wrong?

Checked once, by hand. In `Sources/TattleCore/ProxyServer.swift` the line `if server.rules.isBlocked(host) {` was changed to `if false && server.rules.isBlocked(host) {`, both test layers were run, and the file was restored (`cmp` against the saved copy, then a green run).

Unit tests with the block rule disabled:

```text
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:222:9: Expectation failed: blocked.exitCode != 0
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:223:9: Expectation failed: blocked.stdout == "403"
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:225:9: Expectation failed: blockedPlain.stdout == "403"
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:226:9: Expectation failed: h.origin.receivedHeads.isEmpty
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:231:9: Expectation failed: h.origin.receivedHeads.count == 1
✘ Test "control API: ping is open, everything else needs the token and a loopback Host" recorded an issue at ProxyIntegrationTests.swift:325:9: Expectation failed: refused.stdout == "403"
✘ Test "control API: ping is open, everything else needs the token and a loopback Host" failed after 0.103 seconds with 1 issue.
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:233:9: Expectation failed: eventually { h.store.records().filter { $0.outcome == .closed 
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" recorded an issue at ProxyIntegrationTests.swift:236:9: Expectation failed: refused.count == 2
✘ Test "a blocked host is refused with 403, never contacted, and the attempt is recorded" failed after 2.065 seconds with 7 issues.
✘ Suite "Proxy, end to end with curl -x" failed after 2.066 seconds with 8 issues.
✘ Test run with 54 tests in 9 suites failed after 2.066 seconds with 8 issues.
```

Integration script with the block rule disabled:

```text
  FAIL  proxy answered the CONNECT with: expected 403, got 200
  FAIL  curl failed (exit code is not 0): expected yes, got no
  FAIL  the refusal was recorded: expected 1, got 0
==> 23 passed, 3 failed
```

Only the block rule was mutated. The other rules were not checked this way.

## 2. Integration test with real requests

`./scripts/integration-test.sh` builds `tattle`, starts the proxy on a random port with its data in a temp folder, and sends real requests to `example.com` and `example.org` with `curl -x`.

```text
$ ./scripts/integration-test.sh
==> build
Build complete! (1.72 secs)
==> proxy on 127.0.0.1:52837 (pid 28054), data in /var/folders/z0/gnrq6t757f975sxztt09h_r40000gn/T//tattle-itest.uYpniu
==> 1. listens on loopback only
      listening sockets: 127.0.0.1:52837 
  PASS  every listening socket is 127.0.0.1
==> 2. allowed host over a CONNECT tunnel (https://example.com)
  PASS  curl got an answer from the origin (200)
  PASS  recorded host (example.com)
  PASS  recorded label (itest)
  PASS  recorded session (run1)
  PASS  bytes sent are above zero (True)
  PASS  bytes received are above zero (True)
      recorded: example.com up 585 B, down 4903 B, 1 connection(s)
==> 3. plain HTTP through the proxy (http://example.com)
  PASS  curl got an answer from the origin (200)
  PASS  recorded host (example.com)
  PASS  recorded port ([80])
  PASS  bytes both ways are above zero (True)
==> 4. tattle run gives a command its own port (no label in the request)
  PASS  wrapped command exit code (0)
  PASS  recorded label (wrapped)
  PASS  recorded host (example.com)
  PASS  bytes sent are above zero (True)
==> 5. blocked host is refused (https://example.org)
  PASS  before blocking, the host answers (200)
tattle ▸ blocking example.org. This can break the agent: its requests to this host will fail.
  PASS  tattle block exit code (0)
      curl said: curl: (56) CONNECT tunnel failed, response 403
  PASS  proxy answered the CONNECT with (403)
  PASS  curl failed (exit code is not 0) (yes)
  PASS  the refusal was recorded (1)
  PASS  the host is marked blocked (True)
  PASS  other hosts still work while one is blocked (200)
==> 6. unblock restores it
  PASS  after unblocking, the host answers (200)
==> 7. the control API needs the token
  PASS  summary without a token (401)
  PASS  summary with a foreign Host header (403)
==> 8. finished connections are on disk
  PASS  connections.jsonl has one line per finished connection (yes)
      6 lines; first line:
      {"agent":"itest","bytesDown":4903,"bytesUp":585,"end":"2026-12-08T20:46:54.538Z","host":"example.com","id":"03B745B9-BCBA-409B-AB93-33D6E68E1501","kind":"connect","outcome":"closed","port":443,"samples":[[0,585,4903]],"session":"r

==> 26 passed, 0 failed
```

## 3. The real app, with real tools routed through it

### Build

```text
$ ./scripts/build-app.sh
build/TattleBar.app: valid on disk
build/TattleBar.app: satisfies its Designated Requirement
==> done

$ codesign -dv build/TattleBar.app
Identifier=io.github.techwithtk.TattleBar
Format=app bundle with Mach-O thin (arm64)
Signature=adhoc
TeamIdentifier=not set
```

### Launch

The app was started with `open`. `~/Library/Application Support/TattleBar` did not exist before this.

```text
$ open build/TattleBar.app
$ pgrep -fl TattleBar
29278 ~/CLAUDE SKILLS/agent-netwatch/build/TattleBar.app/Contents/MacOS/TattleBar

$ ls -la ~/Library/Application\ Support/TattleBar
drwx------@   4 <user>  staff   128 Dec  8 12:48 .
-rw-------@   1 <user>  staff     2 Dec  8 12:48 listeners.json
-rw-------@   1 <user>  staff   126 Dec  8 12:48 runtime.json

$ lsof -nP -a -p 29278 -iTCP -sTCP:LISTEN
COMMAND TYPE NODE NAME
TattleBar IPv4 TCP 127.0.0.1:47113 (LISTEN)

$ tattle status
TattleBar 0.1.0 · proxy on 127.0.0.1:47113 · pid 29278
Nothing recorded yet. Try: tattle run claude
```

### Real tools, no prompt

`tattle` below is `build/TattleBar.app/Contents/MacOS/tattle`. Claude Code 2.1.337, Codex CLI 0.149.1, git 2.53.0, curl 8.7.1.
`claude doctor` itself reports that it reached its hosts "via https_proxy".

```text
$ tattle run --label curl curl -sS -o /dev/null -w 'HTTP %{http_code}\n' https://example.com/
tattle ▸ curl through 127.0.0.1:52906 · session 24b52ffd
HTTP 200
tattle ▸ curl · session 24b52ffd · under 1 s
tattle ▸ 1 host · 1 connection · 585 B sent · 4.9 KB received
tattle ▸   example.com      585 B ↑     4.9 KB ↓    1 conn
tattle ▸ receipt: tattle receipt --session 24b52ffd
[exit 0]

$ tattle run claude doctor
tattle ▸ Claude Code through 127.0.0.1:52907 · session 56236d95
Claude Code doctor

[... 12 lines of the tool's own output left out ...]
- API (api.anthropic.com) via https_proxy: answered HTTP 200 in 435 ms
- Sign-in (platform.claude.com) via https_proxy: answered HTTP 200 in 466 ms
[... 5 lines of the tool's own output left out ...]
tattle ▸ Claude Code · session 56236d95 · 1 s
tattle ▸ 3 hosts · 4 connections · 25.9 KB sent · 23.5 KB received · 1 telemetry host
tattle ▸   api.anthropic.com                     15.4 KB ↑    12.4 KB ↓    2 conn  model-api, Anthropic API
tattle ▸   http-intake.logs.us5.datadoghq.com     8.8 KB ↑     5.1 KB ↓    1 conn  telemetry, Datadog log intake
tattle ▸   platform.claude.com                    1.8 KB ↑     6.1 KB ↓    1 conn  auth, Anthropic Console
tattle ▸ receipt: tattle receipt --session 56236d95
[exit 0]

$ tattle run codex doctor --summary
tattle ▸ Codex CLI through 127.0.0.1:52908 · session 3d9834db
Codex Doctor v0.149.1 · macos-aarch64

[... 30 lines of the tool's own output left out ...]
  ✓ websocket    connected (HTTP 101 Switching Protocols) · 15s timeout
  ✓ reachability active provider endpoints are reachable over HTTP

[... 6 lines of the tool's own output left out ...]
tattle ▸ Codex CLI · session 3d9834db · 6 s
tattle ▸ 3 hosts · 5 connections · 6.3 KB sent · 405 KB received
tattle ▸   api.github.com                615 B ↑     381 KB ↓    1 conn  GitHub API
tattle ▸   chatgpt.com                  5.0 KB ↑    14.9 KB ↓    3 conn  chatgpt.com
tattle ▸   persistent.oaistatic.com      669 B ↑     9.2 KB ↓    1 conn  persistent.oaistatic.com
tattle ▸ receipt: tattle receipt --session 3d9834db
[exit 0]

$ tattle run git ls-remote https://github.com/git/git HEAD
tattle ▸ git through 127.0.0.1:52909 · session f1dad2e6
dbf0ae4b031f87a2770f0f1c1d9c7db24354236f	HEAD
tattle ▸ git · session f1dad2e6 · 1 s
tattle ▸ 1 host · 1 connection · 908 B sent · 345 KB received
tattle ▸   github.com      908 B ↑     345 KB ↓    1 conn  GitHub
tattle ▸ receipt: tattle receipt --session f1dad2e6
[exit 0]
```

### One real prompt

The only request in this whole verification that spent tokens. MCP servers were switched off for this call (`--strict-mcp-config`, `ENABLE_CLAUDEAI_MCP_SERVERS=false`) so that private connector hosts would not end up in a public picture. A normal session can contact more hosts than this one did.

```text
$ ENABLE_CLAUDEAI_MCP_SERVERS=false tattle run claude -p 'Reply with only the word: ok' --model haiku --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence --disable-slash-commands
tattle ▸ Claude Code through 127.0.0.1:52910 · session 823ca856
[... 1 line of the tool's own output left out: an account warning ...]
ok
tattle ▸ Claude Code · session 823ca856 · 4 s
tattle ▸ 2 hosts · 9 connections · 2.8 MB sent · 104 KB received · 1 telemetry host
tattle ▸   api.anthropic.com                      2.8 MB ↑    99.5 KB ↓    8 conn  model-api, Anthropic API
tattle ▸   http-intake.logs.us5.datadoghq.com    80.8 KB ↑     4.6 KB ↓    1 conn  telemetry, Datadog log intake
tattle ▸ receipt: tattle receipt --session 823ca856
[exit 0]
```

This session is the one in `docs/receipt.png` and `docs/receipt.md`.

### Blocking, in the real app

```text
$ tattle block example.org
tattle ▸ blocking example.org. This can break the agent: its requests to this host will fail.
example.org
$ tattle run --label curl curl -sS -o /dev/null -w 'HTTP %{http_code}\n' https://example.org/
tattle ▸ curl through 127.0.0.1:52911 · session 74511901
curl: (56) CONNECT tunnel failed, response 403
HTTP 000
tattle ▸ curl · session 74511901 · under 1 s
tattle ▸ 1 host · 0 connections · 0 B sent · 0 B received · 1 blocked
tattle ▸   example.org        0 B ↑        0 B ↓    0 conn  BLOCKED, 1 refused
tattle ▸ receipt: tattle receipt --session 74511901
[exit 56]
$ tattle blocked
example.org
```

### Quit and restart: history survives

```text
$ kill -TERM 29278   # quit the app
app exited
$ ls ~/Library/Application\ Support/TattleBar
blocked-hosts.json
connections.jsonl
listeners.json
$ wc -l connections.jsonl
      21
$ lsof -nP -iTCP:47113 -sTCP:LISTEN
(nothing listening)

$ tattle unblock example.org   # app is closed: the command starts it
tattle ▸ starting TattleBar.app
No hosts are blocked.

$ tattle status --all   # after the restart
TattleBar 0.1.0 · proxy on 127.0.0.1:47113 · pid 30435

git · session f1dad2e6 · 1 s
1 host · 1 connection · 908 B sent · 345 KB received
  github.com      908 B ↑     345 KB ↓    1 conn  GitHub

Codex CLI · session 3d9834db · 6 s
3 hosts · 5 connections · 6.3 KB sent · 405 KB received
  api.github.com                615 B ↑     381 KB ↓    1 conn  GitHub API
  chatgpt.com                  5.0 KB ↑    14.9 KB ↓    3 conn  chatgpt.com
  persistent.oaistatic.com      669 B ↑     9.2 KB ↓    1 conn  persistent.oaistatic.com

Claude Code · 2 sessions · 28 s
3 hosts · 13 connections · 2.9 MB sent · 128 KB received · 1 telemetry host
  api.anthropic.com                      2.8 MB ↑     112 KB ↓   10 conn  model-api, Anthropic API
  http-intake.logs.us5.datadoghq.com    89.6 KB ↑     9.6 KB ↓    2 conn  telemetry, Datadog log intake
  platform.claude.com                    1.8 KB ↑     6.1 KB ↓    1 conn  auth, Anthropic Console

curl · 2 sessions · 48 s
2 hosts · 1 connection · 585 B sent · 4.9 KB received · 1 blocked
  example.com      585 B ↑     4.9 KB ↓    1 conn
  example.org        0 B ↑        0 B ↓    0 conn  1 refused
[exit 0]
```

After this the app was quit and `~/Library/Application Support/TattleBar` was deleted, so the machine is as it was. The 21 recorded connections were first copied to `docs/demo-session/connections.jsonl`.

### The one-command demo

Run on 2026-12-09 on the final build, with TattleBar already running. When it is not running, the first line is `tattle ▸ starting TattleBar.app`.

```text
$ ./scripts/demo.sh
tattle ▸ curl through 127.0.0.1:51012 · session 1490256b
tattle ▸ curl · session 1490256b · under 1 s
tattle ▸ 1 host · 1 connection · 585 B sent · 4.9 KB received
tattle ▸   example.com      585 B ↑     4.9 KB ↓    1 conn
tattle ▸ receipt: tattle receipt --session 1490256b
tattle ▸ Claude Code through 127.0.0.1:51013 · session dc111769
tattle ▸ Claude Code · session dc111769 · 1 s
tattle ▸ 3 hosts · 4 connections · 26.4 KB sent · 58.1 KB received · 1 telemetry host
tattle ▸   api.anthropic.com                     15.8 KB ↑    47.0 KB ↓    2 conn  model-api, Anthropic API
tattle ▸   http-intake.logs.us5.datadoghq.com     8.8 KB ↑     5.1 KB ↓    1 conn  telemetry, Datadog log intake
tattle ▸   platform.claude.com                    1.8 KB ↑     6.1 KB ↓    1 conn  auth, Anthropic Console
tattle ▸ receipt: tattle receipt --session dc111769
tattle ▸ Codex CLI through 127.0.0.1:51014 · session 3399ff15
tattle ▸ Codex CLI · session 3399ff15 · 9 s
tattle ▸ 3 hosts · 5 connections · 6.3 KB sent · 382 KB received
tattle ▸   api.github.com                615 B ↑     356 KB ↓    1 conn  GitHub API
tattle ▸   chatgpt.com                  5.0 KB ↑    14.9 KB ↓    3 conn  chatgpt.com
tattle ▸   persistent.oaistatic.com      669 B ↑    11.7 KB ↓    1 conn  persistent.oaistatic.com
tattle ▸ receipt: tattle receipt --session 3399ff15

TattleBar 0.1.0 · proxy on 127.0.0.1:47113 · pid 18859

Codex CLI · session 3399ff15 · 9 s
3 hosts · 5 connections · 6.3 KB sent · 382 KB received
  api.github.com                615 B ↑     356 KB ↓    1 conn  GitHub API
  chatgpt.com                  5.0 KB ↑    14.9 KB ↓    3 conn  chatgpt.com
  persistent.oaistatic.com      669 B ↑    11.7 KB ↓    1 conn  persistent.oaistatic.com

Claude Code · session dc111769 · 1 s
3 hosts · 4 connections · 26.4 KB sent · 58.1 KB received · 1 telemetry host
  api.anthropic.com                     15.8 KB ↑    47.0 KB ↓    2 conn  model-api, Anthropic API
  http-intake.logs.us5.datadoghq.com     8.8 KB ↑     5.1 KB ↓    1 conn  telemetry, Datadog log intake
  platform.claude.com                    1.8 KB ↑     6.1 KB ↓    1 conn  auth, Anthropic Console

curl · session 1490256b · under 1 s
1 host · 1 connection · 585 B sent · 4.9 KB received
  example.com      585 B ↑     4.9 KB ↓    1 conn

The TattleBar window is open: one card per agent, one row per host.
Closing it leaves TattleBar running in the menu bar.

Bring the window back:   "~/CLAUDE SKILLS/agent-netwatch/build/TattleBar.app/Contents/MacOS/tattle" show
Watch a real session:    "~/CLAUDE SKILLS/agent-netwatch/build/TattleBar.app/Contents/MacOS/tattle" run claude
```

Straight after it, the window server listed one TattleBar window on screen (width, height, x, y):

```text
$ .build/support/onscreen-windows <pid>
460 844 730 90
```

### Opening the app shows a window

Added on 2026-12-09. The author ran `./scripts/demo.sh` on the first version, then reported that nothing opened.

**What the system log shows for that run.** The lines TattleBar logged for Apple events (`log show`, predicate on the process and the `com.apple.appleevents` subsystem):

```text
2026-12-09 02:24:45.464 I  TattleBar[7715:e7e8] [com.apple.appleevents:receive] RECEIVED:(aevt,rapp) {aevt,rapp target=Siri  returnID=-588}...
2026-12-09 02:24:56.711 I  TattleBar[7715:e7e8] [com.apple.appleevents:receive] RECEIVED:(aevt,rapp) {aevt,rapp target=Siri  returnID=-19760}...
2026-12-09 02:24:56.907 I  TattleBar[7715:e7e8] [com.apple.appleevents:receive] RECEIVED:(aevt,rapp) {aevt,rapp target=Siri  returnID=6290}...
2026-12-09 02:27:55.029 I  TattleBar[7715:e7e8] [com.apple.appleevents:receive] RECEIVED:(aevt,rapp) {aevt,rapp target=Siri  returnID=22830}...
2026-12-09 02:27:55.197 I  TattleBar[7715:e7e8] [com.apple.appleevents:receive] RECEIVED:(aevt,rapp) {aevt,rapp target=Siri  returnID=17163}...
```

`rapp` is "reopen application": what macOS sends an app that is already running when someone opens it again. The sender, pid 698, was `/System/Applications/Siri AI.app`. The demo's last connection had closed at 02:24:23, so these came after the script finished. The app was opened through Siri AI at three moments, came to the front each time, and showed nothing: it had no window, no Dock icon and no code for that event. Whether the menu-bar icon was also clicked cannot be told from the log.

**The check, before the fix.** `scripts/window-check.sh` opens the app the same way and asks the window server how many ordinary windows the process has on screen:

```text
$ ./scripts/window-check.sh
1. started by a command
tattle ▸ starting TattleBar.app
  ok    no window when `tattle run` starts it
2. opened again while running
  FAIL  a window after it is opened again: wanted 1 window(s), saw 0
3. opened when it was not running
  FAIL  a window at launch: wanted 1 window(s), saw 0
4. tattle show
  FAIL  `tattle show` did not start TattleBar
  FAIL  still one window when `tattle show` runs again: wanted 1 window(s), saw 0

1 passed, 4 failed
```

**The fix.** Opening the app now shows a window with the same panel (`Sources/TattleBarApp/PanelWindow.swift`), at launch and on every reopen. `tattle run` starts the app with `--background`, so it opens no window. `tattle show` opens the window from a terminal.

**The check, after the fix**, on the final build:

```text
$ ./scripts/window-check.sh
1. started by a command
tattle ▸ starting TattleBar.app
  ok    no window when `tattle run` starts it
2. opened again while running
  ok    a window after it is opened again (460x844 at 730,90)
3. opened when it was not running
  ok    a window at launch (460x844 at 730,90)
4. tattle show
  ok    a window when `tattle show` starts it (460x844 at 730,90)
  ok    still one window when `tattle show` runs again (460x844 at 730,90)

5 passed, 0 failed
```

The numbers are width x height at x,y, as the window server reports them: a 460-point-wide window, centred on the 1920-point-wide display the pointer was on. After the change, `./scripts/test.sh` still passes 54 tests and `./scripts/integration-test.sh` still passes 26 checks.

**What is in the window.** `docs/window.png` is the live window's own content, with the data recorded by the author's run:

![The TattleBar window](docs/window.png)

How it was made: a temporary signal handler, in a build that was not committed, asked the window's view to draw itself into a bitmap (`cacheDisplay`). It is the real view tree at its real size, but **it is not a screen capture**, because that needs the screen-recording permission and none was requested. The committed code does not contain the handler.

### The Receipt button, pressed by the author

On 2026-12-09 the author pressed Receipt on the Codex CLI card in the window and reported that Finder opened. The two files it wrote:

```text
$ cd ~/Library/Application\ Support/TattleBar/receipts && wc -c * && head -3 *.md
     818 receipt-codex-20261209-024159.md
  252964 receipt-codex-20261209-024159.png
  253782 total
# TattleBar session receipt

**Codex CLI, 9 s: 3 hosts, 6.3 KB sent**
```

The numbers in both files match what `tattle status` printed for session `3399ff15` in the demo run above: 3 hosts, 5 connections, 6.3 KB sent, 382 KB received. The picture was opened and read: it shows the same three hosts and totals.

Seen by whom: the files on disk were checked here. That Finder opened is the author's report. Whether the picture was also copied to the clipboard was not checked.

### The dropdown under the menu-bar icon

Added on 2026-12-09, after the window fix. A script cannot click a menu-bar icon on macOS 27.2.1 (section 5, item 1), so the two clicks below were made by hand: through the Claude desktop app's screen control, which the author approved each time, with Finder in front. The icon was in the external display's menu bar, the left-most of the small icons on the right.

**First click, on the build with the window fix.** Every window the process had on screen straight after it, from a scratch probe that asks the window server (the same numbers now come from `.build/support/onscreen-windows <pid> --all`), and the two lines the app logged:

```text
03:25:30
TATTLEBAR layer=101 x=1397 y=33 460x93
TATTLEBAR layer=0 x=1456 y=559 464x521
```

```text
2026-12-09 03:25:21.133 I  TattleBar[18859:2068b] [com.apple.AppKit:StatusBar] 0 menu bar navigation requesting select item at 4755.945427
2026-12-09 03:25:21.135 I  TattleBar[18859:2068b] [com.apple.AppKit:StatusBar] 0 begin expanded interface session at 4755.945427
```

Layer 101 is the dropdown, layer 0 the ordinary window. So the click arrives and a dropdown opens, 460 points wide and 93 high. 93 points is the title row plus the footer. There was no list.

**Cause.** The list is a scroll view. A scroll view accepts any height down to zero, and macOS opened the dropdown at the smallest height its content accepts. The app can report both numbers. On that build, for the recorded demo session:

```text
$ build/TattleBar.app/Contents/MacOS/TattleBar --render-dropdown-size --home docs/demo-session
dropdown, all recorded data: asks for 460 x 653 points, can be squeezed to 93; everything at full height: 928
dropdown, first connection only: asks for 460 x 265 points, can be squeezed to 93; everything at full height: 265
```

The same 93.

**The check, before the fix.** Check 5 of `scripts/window-check.sh`, run alone:

```text
5. the dropdown under the menu-bar icon
  FAIL  all recorded data: wanted 653 points and no squeezing; it asks for 653 and can be squeezed to 93
  FAIL  first connection only: wanted 265 points and no squeezing; it asks for 265 and can be squeezed to 93
0 passed, 2 failed
```

**The fix.** Outside a window the panel now has exactly one height: its content's, with the list capped at 560 points (`MenuPanel` in `Sources/TattleBarApp/MenuViews.swift`). A third case, nothing recorded yet, was added to the check with it.

**After the fix**, the whole script:

```text
$ ./scripts/window-check.sh
1. started by a command
tattle ▸ starting TattleBar.app
  ok    no window when `tattle run` starts it
2. opened again while running
  ok    a window after it is opened again (460x844 at 730,90)
3. opened when it was not running
  ok    a window at launch (460x844 at 730,90)
4. tattle show
  ok    a window when `tattle show` starts it (460x844 at 730,90)
  ok    still one window when `tattle show` runs again (460x844 at 730,90)
5. the dropdown under the menu-bar icon
  ok    all recorded data: 653 points high, and cannot be squeezed
  ok    first connection only: 265 points high, and cannot be squeezed
  ok    nothing recorded yet: 235 points high, and cannot be squeezed

8 passed, 0 failed
```

**Second click, on the fixed build**, made the same way:

```text
03:38:49
TATTLEBAR layer=101 x=1430 y=33 460x653
TATTLEBAR layer=0 x=730 y=90 460x844
```

```text
2026-12-09 03:38:42.996 I  TattleBar[27856:36773] [com.apple.AppKit:StatusBar] 0 menu bar navigation requesting select item at 5557.802919
2026-12-09 03:38:42.997 I  TattleBar[27856:36773] [com.apple.AppKit:StatusBar] 0 begin expanded interface session at 5557.802919
```

460 x 653: the height the app asks for with the data it held then. The dropdown closed again on a click on the desktop. After the change, `./scripts/test.sh` still passes 54 tests and `./scripts/integration-test.sh` still passes 26 checks.

What this shows and what it does not:

1. Shown: the icon is in the menu bar of the external display, a click on it reaches the app, the dropdown opens, and it is the right size.
2. Not shown: what the dropdown draws. The screen-control tool leaves TattleBar's windows out of its own captures, so only the size was read.

### Which tools honour the proxy variables

Node.js 25.7.0, Python 3.15.2, npm 11.10.1, git 2.53.0. The second run shows the limit: without `NODE_USE_ENV_PROXY=1`, Node's `fetch` got its answer (`status 200`) and the proxy recorded nothing.

```text
$ tattle run --label node node -e fetch('https://example.com').then(r=>console.log('status',r.status))
tattle ▸ node through 127.0.0.1:52915 · session cfaadde8
status 200
tattle ▸ node · session cfaadde8 · under 1 s
tattle ▸ 1 host · 1 connection · 1.9 KB sent · 6.3 KB received
tattle ▸   example.com     1.9 KB ↑     6.3 KB ↓    1 conn
tattle ▸ receipt: tattle receipt --session cfaadde8
[exit 0]

$ tattle run --label node-noenv --no-node-env node -e fetch('https://example.com').then(r=>console.log('status',r.status))
tattle ▸ node-noenv through 127.0.0.1:52916 · session fe422a26
status 200
tattle ▸ 0 connections recorded for session fe422a26.
tattle ▸ Either node made no network requests, or it ignores HTTPS_PROXY / HTTP_PROXY / ALL_PROXY.
[exit 0]

$ tattle run --label python python3 -c import urllib.request;print('status',urllib.request.urlopen('https://example.com').status)
tattle ▸ python through 127.0.0.1:52917 · session 37f5262f
status 200
tattle ▸ python · session 37f5262f · under 1 s
tattle ▸ 1 host · 1 connection · 1.8 KB sent · 6.6 KB received
tattle ▸   example.com     1.8 KB ↑     6.6 KB ↓    1 conn
tattle ▸ receipt: tattle receipt --session 37f5262f
[exit 0]

$ tattle run npm view left-pad version
tattle ▸ npm through 127.0.0.1:52918 · session c623e473
1.3.0
tattle ▸ npm · session c623e473 · under 1 s
tattle ▸ 1 host · 1 connection · 2.1 KB sent · 5.0 KB received
tattle ▸   registry.npmjs.org     2.1 KB ↑     5.0 KB ↓    1 conn  npm registry
tattle ▸ receipt: tattle receipt --session c623e473
[exit 0]

$ tattle run --label giturl --label-in-url git ls-remote https://github.com/git/git HEAD
tattle ▸ giturl through 127.0.0.1:47113 · session 422b51e6
dbf0ae4b031f87a2770f0f1c1d9c7db24354236f	HEAD
tattle ▸ 0 connections recorded for session 422b51e6.
tattle ▸ Either git made no network requests, or it ignores HTTPS_PROXY / HTTP_PROXY / ALL_PROXY.
tattle ▸ With --label-in-url, tools that send no proxy credentials (git, for one) show up under Unlabeled.
[exit 0]
```

The last run used `--label-in-url`. git sent no proxy credentials, so its traffic landed under Unlabeled:

```text
$ tattle status --all | grep -A3 -i unlabeled
Unlabeled · 1 s
1 host · 1 connection · 908 B sent · 345 KB received
  github.com      908 B ↑     345 KB ↓    1 conn  GitHub
```

That is why `tattle run` gives each command its own port by default (see DECISIONS.md).

## 4. Pictures of the UI with real recorded data

| File | What it is |
|---|---|
| `docs/panel.png` | The menu-bar panel, "Latest run" view |
| `docs/panel-all-time.png` | The same panel, "All time" view |
| `docs/receipt.png`, `docs/receipt.md` | Receipt for the one real prompt above |
| `docs/demo.gif`, `docs/demo.mp4` | The panel at 36 moments of the recorded 49 seconds, played back over 12 seconds |
| `docs/demo-session/connections.jsonl` | The 21 recorded connections every picture above is drawn from |
| `docs/window.png` | The live window, with the author's own first run. Made differently: see "Opening the app shows a window" in section 3 |

How they were made: `./scripts/make-demo.sh` runs `TattleBar --render-menu`, `--render-receipt` and `--render-frames`. Those draw the app's own SwiftUI views (`MenuPanel`, `ReceiptView`) off-screen with `ImageRenderer`, from `connections.jsonl`. ffmpeg joins the frames.

```text
$ ./scripts/make-demo.sh
panel: docs/panel.png (21 recorded connections, as of 2026-12-08T20:49:49.185Z)
panel: docs/panel-all-time.png (21 recorded connections, as of 2026-12-08T20:49:49.185Z)
receipt: docs/receipt.png (Claude Code, 5 s: 2 hosts, 2.8 MB sent)
frames: 36 in <temp folder>, real time span 49 s
89K docs/demo.gif
501K docs/demo.mp4
```

These are renders of the real views with real data. **They are not screenshots of the menu bar.** No screen capture was made, because that needs the screen-recording permission and none was requested.

## 5. Not verified

1. **What the dropdown draws, and most buttons.** Confirmed with a real click: the menu-bar icon is shown on the external display, a click opens the dropdown, and it is the right size (section 3). Not confirmed: what is drawn inside it on screen. The same view is drawn on screen in the window and off-screen for the pictures in section 4. A click on the icon cannot be made from code on macOS 27.2.1: `performClick` and a synthesized mouse click open nothing, and they open nothing for a bare 20-line `MenuBarExtra` test app either. One button has been pressed by a person: Receipt, in the window (section 3). The others have been pressed by nobody and by no test: Block, Unblock, Copy command, Clear, Quit, the Latest run / All time switch. Blocking and unblocking were exercised through `tattle` and the tests, which call the same core code. The Receipt button's copy to the clipboard was not checked.
2. **The menu-bar icon on a full menu bar.** On this Mac's built-in display (1470 points wide, with a notch) the app's menu-bar item was placed at x -1505, off the left edge of a display that starts at -1470. A bare test app's item was placed the same way. That is consistent with macOS hiding items that do not fit, so the icon was probably not shown on that display. Nobody looked at it there. On the external display it was seen (section 3).
3. **Gemini CLI.** Version 0.31.0 is installed. `gemini --list-extensions` and `gemini mcp list` made no network requests, and no prompt was run, to stay inside one token-spending request. Whether Gemini CLI honours the proxy variables is unknown.
4. **Cursor CLI, aider, opencode, amp, goose.** Not installed. Not tested.
5. **Interactive agent sessions.** No interactive `claude` or `codex` session was run through the proxy: only `doctor` commands and one `claude -p` call. Long sessions, tool subprocesses, MCP servers and streaming over many minutes are untested.
6. **Any macOS other than 27.2.1, and Intel Macs.** The package declares macOS 14 as its minimum. That was never run. The build is for the machine's own architecture only.
7. **Another Mac.** The app is ad-hoc signed and not notarized. How Gatekeeper treats a copy moved to another Mac was not tested.
8. **Load.** The largest transfers seen were 2.8 MB up and 444 KB down. Many connections at once, large downloads, and hours of uptime are untested.
9. **Hard crashes.** Open connections are written to disk when they close or when the app quits. `kill -9` during a transfer was not tested and is expected to lose the open connections.
10. **Sleep, wake and network changes** while a tunnel is open.
11. **IPv6-only destinations.**
12. **The known-hosts list beyond what is cited.** 18 entries were checked against one Anthropic page on 2026-12-08. 2 are observations with no confirmed purpose. No Gemini, Cursor or other vendor hosts are listed, because no official page naming them was found.
13. **The window when macOS tiles it.** After the author dragged the window to a corner of the screen, the window server reported it as 464 x 521, 4 points wider than the panel. How that looks was not checked.
