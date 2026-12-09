import Foundation
import TattleCore

// tattle: start a command with the proxy variables set, so TattleBar can show where it connects.
// It changes the environment of that one command only. It never touches the system proxy,
// shell profiles, or anything outside TattleBar's own folder.

// MARK: Output helpers

func say(_ text: String) {
    FileHandle.standardError.write(Data(("tattle ▸ " + text + "\n").utf8))
}

func fail(_ text: String, code: Int32 = 1) -> Never {
    say(text)
    exit(code)
}

func out(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

let usage = """
tattle \(Tattle.version): see which hosts a coding agent contacts.

  tattle run [options] <command> [args...]   start a command through the proxy
      --label NAME        name shown in TattleBar (default: the command's name)
      --label-in-url      use the shared port with the label in the proxy URL,
                          instead of a dedicated port for this run
      --no-node-env       do not set NODE_USE_ENV_PROXY=1
      --quiet             no summary when the command exits
  tattle show                                open the TattleBar window
  tattle status [--all] [--json]             what has been recorded
  tattle receipt [--session ID | --agent NAME] [--all] [-o FILE]
                                             a session as markdown
  tattle env [--label NAME]                  print the variables, to set them yourself
  tattle block HOST | unblock HOST | blocked refuse connections to a host
  tattle serve [--port N]                    run the proxy without the menu-bar app
  tattle version

Examples:
  tattle run claude
  tattle run --label my-script -- python3 fetch.py

It sees host names and byte counts. It never decrypts TLS and never sees content.
A program that ignores HTTPS_PROXY / HTTP_PROXY / ALL_PROXY is invisible to it.
"""

// MARK: Finding the proxy

/// The `.app` bundle this binary lives in, if it does.
func enclosingApp() -> URL? {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
    let macOS = executable.deletingLastPathComponent()
    let contents = macOS.deletingLastPathComponent()
    let app = contents.deletingLastPathComponent()
    guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
        return nil
    }
    return app
}

/// Returns the running proxy. Starts TattleBar.app if this binary is inside it.
func requireProxy() -> RuntimeInfo {
    if let running = ProxyRuntime.running() { return running }
    if let app = enclosingApp() {
        say("starting \(app.lastPathComponent)")
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // In the background, without its window: the command being started keeps the focus.
        open.arguments = ["-g", app.path, "--args", "--background"]
        try? open.run()
        open.waitUntilExit()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let running = ProxyRuntime.running() { return running }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }
    fail("TattleBar is not running. Open TattleBar.app, or run `tattle serve` in another terminal.", code: 69)
}

/// Opens the TattleBar window, starting the app first if needed. Opening the app is all it
/// takes: the app shows its window whenever it is opened by hand.
func showCommand() -> Never {
    guard let app = enclosingApp() else {
        fail("`tattle show` works from the copy of tattle inside TattleBar.app. Open TattleBar.app instead.", code: 69)
    }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [app.path]
    do { try open.run() } catch { fail("could not open \(app.path): \(error.localizedDescription)") }
    open.waitUntilExit()
    exit(open.terminationStatus)
}

func makeSessionID() -> String {
    (0..<4).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
}

/// Splits `--flag value` options from the rest. Stops at `--` or the first non-option.
struct Options {
    var values: [String: String] = [:]
    var flags: Set<String> = []
    var rest: [String] = []

    init(_ arguments: [String], valueOptions: Set<String>, flagOptions: Set<String>, stopAtFirstPositional: Bool) {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                rest.append(contentsOf: arguments[(index + 1)...])
                return
            }
            if valueOptions.contains(argument) {
                guard index + 1 < arguments.count else { fail("\(argument) needs a value") }
                values[argument] = arguments[index + 1]
                index += 2
                continue
            }
            if flagOptions.contains(argument) {
                flags.insert(argument)
                index += 1
                continue
            }
            if argument.hasPrefix("-") && argument != "-" {
                fail("unknown option \(argument). Try `tattle help`.")
            }
            if stopAtFirstPositional {
                rest.append(contentsOf: arguments[index...])
                return
            }
            rest.append(argument)
            index += 1
        }
    }
}

// MARK: Proxy environment

/// The variables that point one command at the proxy.
func proxyEnvironment(label: String, session: String, port: UInt16, labelInURL: Bool, nodeEnv: Bool, base: [String: String]) -> [String: String] {
    let url = labelInURL ? "http://\(label):\(session)@127.0.0.1:\(port)" : "http://127.0.0.1:\(port)"
    var environment: [String: String] = [:]
    for name in ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy"] {
        environment[name] = url
    }
    // Local servers (MCP on localhost, dev servers) stay direct.
    let local = ["localhost", "127.0.0.1", "::1"]
    var noProxy = (base["NO_PROXY"] ?? base["no_proxy"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    for host in local where !noProxy.contains(host) { noProxy.append(host) }
    environment["NO_PROXY"] = noProxy.joined(separator: ",")
    environment["no_proxy"] = noProxy.joined(separator: ",")
    if nodeEnv {
        // Node 24+ only honours the proxy variables for fetch/http when this is set.
        environment["NODE_USE_ENV_PROXY"] = "1"
    }
    environment["TATTLE_LABEL"] = label
    environment["TATTLE_SESSION"] = session
    return environment
}

// MARK: Running a command

nonisolated(unsafe) var childPID: pid_t = 0

func forwardSignal(_ signal: Int32) {
    if childPID > 0 { kill(childPID, signal) }
}

/// Starts the command in this terminal and waits for it. Returns its exit code.
func spawnAndWait(_ arguments: [String], environment: [String: String]) -> Int32 {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    // The child gets default Ctrl-C handling even though this process ignores it below.
    var defaults = sigset_t()
    sigemptyset(&defaults)
    sigaddset(&defaults, SIGINT)
    sigaddset(&defaults, SIGQUIT)
    posix_spawnattr_setsigdefault(&attributes, &defaults)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))

    var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
    argv.append(nil)
    var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
    envp.append(nil)
    defer {
        for pointer in argv { free(pointer) }
        for pointer in envp { free(pointer) }
    }

    // Ctrl-C belongs to the command, not to this wrapper.
    signal(SIGINT, SIG_IGN)
    signal(SIGQUIT, SIG_IGN)

    var pid: pid_t = 0
    let status = posix_spawnp(&pid, arguments[0], nil, &attributes, argv, envp)
    guard status == 0 else {
        say("could not start \(arguments[0]): \(String(cString: strerror(status)))")
        return status == ENOENT ? 127 : 126
    }
    childPID = pid
    signal(SIGTERM) { forwardSignal($0) }
    signal(SIGHUP) { forwardSignal($0) }

    var waitStatus: Int32 = 0
    while waitpid(pid, &waitStatus, 0) == -1 && errno == EINTR {}
    childPID = 0
    signal(SIGINT, SIG_DFL)
    signal(SIGQUIT, SIG_DFL)

    let terminatingSignal = waitStatus & 0x7f
    if terminatingSignal == 0 { return (waitStatus >> 8) & 0xff }
    return 128 + terminatingSignal
}

func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
    let count = text.count
    guard count < width else { return text }
    let padding = String(repeating: " ", count: width - count)
    return left ? padding + text : text + padding
}

func describe(_ agent: AgentDTO, to write: (String) -> Void) {
    let duration = Format.duration(max(0, agent.lastSeen.timeIntervalSince(agent.start)))
    var title = agent.displayName
    if let session = agent.session { title += " · session \(session)" }
    if agent.sessions > 1 { title += " · \(agent.sessions) sessions" }
    write("\(title) · \(duration)")
    var totals = "\(Format.count(agent.hosts.count, "host")) · \(Format.count(agent.connections, "connection")) · "
        + "\(Format.bytes(agent.bytesUp)) sent · \(Format.bytes(agent.bytesDown)) received"
    if agent.telemetryHosts > 0 { totals += " · \(Format.count(agent.telemetryHosts, "telemetry host"))" }
    if agent.blockedAttempts > 0 { totals += " · \(agent.blockedAttempts) blocked" }
    write(totals)
    let width = min(48, agent.hosts.map(\.host.count).max() ?? 0)
    for host in agent.hosts {
        var line = "  " + pad(host.host, width)
            + "  " + pad(Format.bytes(host.bytesUp), 9, left: true) + " ↑"
            + "  " + pad(Format.bytes(host.bytesDown), 9, left: true) + " ↓"
            + "  " + pad("\(host.connections) conn", 8, left: true)
        var tags: [String] = []
        if let category = host.category, category != "observed", category != "other" { tags.append(category) }
        if let owner = host.owner { tags.append(owner) }
        if host.blocked { tags.append("BLOCKED") }
        if host.blockedAttempts > 0 { tags.append("\(host.blockedAttempts) refused") }
        if host.failed > 0 { tags.append("\(host.failed) failed") }
        if !tags.isEmpty { line += "  " + tags.joined(separator: ", ") }
        write(line)
    }
}

// MARK: Commands

func runCommand(_ arguments: [String]) -> Never {
    let options = Options(
        arguments,
        valueOptions: ["--label"],
        flagOptions: ["--label-in-url", "--no-node-env", "--quiet"],
        stopAtFirstPositional: true
    )
    guard let command = options.rest.first else { fail("run needs a command, for example: tattle run claude") }
    let rawLabel = options.values["--label"] ?? URL(fileURLWithPath: command).lastPathComponent
    guard let label = AttributionParser.sanitize(rawLabel) else { fail("the label \"\(rawLabel)\" has no usable characters") }

    let runtime = requireProxy()
    let client = ControlClient(runtime: runtime)
    let session = makeSessionID()
    var port = runtime.port
    // Default: a port of its own for this run. Every connection to it is attributed to this run,
    // including tools (git, for one) that do not send the label from the proxy URL unprompted.
    let ownPort = !options.flags.contains("--label-in-url")
    if ownPort {
        guard let response = client.request("listener", query: ["label": label, "session": session], method: "POST"),
              response.status == 200,
              let listener = try? ControlAPI.decoder().decode(ListenerDTO.self, from: response.body) else {
            fail("could not open a port for \(label)")
        }
        port = listener.port
    }

    let base = ProcessInfo.processInfo.environment
    let hadProxy = ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]
        .contains { !(base[$0] ?? "").isEmpty }
    var environment = base
    environment.merge(
        proxyEnvironment(
            label: label,
            session: session,
            port: port,
            labelInURL: !ownPort,
            nodeEnv: !options.flags.contains("--no-node-env"),
            base: base
        )
    ) { _, new in new }

    let quiet = options.flags.contains("--quiet")
    if !quiet {
        say("\(AgentNames.display(for: label)) through 127.0.0.1:\(port) · session \(session)")
        if hadProxy {
            say("note: a proxy variable was already set. It is replaced for this command; chaining proxies is not supported yet.")
        }
    }

    let code = spawnAndWait(options.rest, environment: environment)
    if ownPort {
        _ = client.request("listener/close", query: ["port": String(port)], method: "POST")
    }

    if !quiet {
        Thread.sleep(forTimeInterval: 0.4)  // let the last connections close
        if let agent = client.summary(query: ["session": session])?.agents.first {
            describe(agent, to: say)
            say("receipt: tattle receipt --session \(session)")
        } else {
            say("0 connections recorded for session \(session).")
            say("Either \(command) made no network requests, or it ignores HTTPS_PROXY / HTTP_PROXY / ALL_PROXY.")
            if !ownPort {
                say("With --label-in-url, tools that send no proxy credentials (git, for one) show up under Unlabeled.")
            }
        }
    }
    exit(code)
}

func envCommand(_ arguments: [String]) -> Never {
    let options = Options(arguments, valueOptions: ["--label"], flagOptions: ["--no-node-env"], stopAtFirstPositional: false)
    guard let label = AttributionParser.sanitize(options.values["--label"] ?? "shell") else { fail("bad label") }
    let runtime = requireProxy()
    let environment = proxyEnvironment(
        label: label,
        session: makeSessionID(),
        port: runtime.port,
        labelInURL: true,
        nodeEnv: !options.flags.contains("--no-node-env"),
        base: ProcessInfo.processInfo.environment
    )
    out("# Paste into the shell where you start the agent. Nothing is written to your shell profile.")
    for (name, value) in environment.sorted(by: { $0.key < $1.key }) {
        out("export \(name)='\(value)'")
    }
    exit(0)
}

func statusCommand(_ arguments: [String]) -> Never {
    let options = Options(arguments, valueOptions: [], flagOptions: ["--all", "--json"], stopAtFirstPositional: false)
    guard let runtime = ProxyRuntime.running() else {
        out("TattleBar is not running.")
        exit(69)
    }
    let client = ControlClient(runtime: runtime)
    let query = ["scope": options.flags.contains("--all") ? "all" : "latest"]
    if options.flags.contains("--json") {
        guard let response = client.request("summary", query: query), response.status == 200 else { fail("no answer from the proxy") }
        out(response.text)
        exit(0)
    }
    guard let summary = client.summary(query: query) else { fail("no answer from the proxy") }
    out("TattleBar \(summary.version) · proxy on 127.0.0.1:\(runtime.port) · pid \(runtime.pid)")
    if !summary.blocked.isEmpty { out("blocked: " + summary.blocked.joined(separator: ", ")) }
    if summary.agents.isEmpty {
        out("Nothing recorded yet. Try: tattle run claude")
    }
    for agent in summary.agents {
        out("")
        describe(agent, to: out)
    }
    exit(0)
}

func receiptCommand(_ arguments: [String]) -> Never {
    let options = Options(arguments, valueOptions: ["--session", "--agent", "-o"], flagOptions: ["--all"], stopAtFirstPositional: false)
    let runtime = requireProxy()
    var query: [String: String] = [:]
    if let session = options.values["--session"] { query["session"] = session }
    if let agent = options.values["--agent"] { query["agent"] = agent }
    if options.flags.contains("--all") { query["scope"] = "all" }
    guard let response = ControlClient(runtime: runtime).request("receipt.md", query: query) else { fail("no answer from the proxy") }
    guard response.status == 200 else { fail(response.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    if let path = options.values["-o"] {
        do {
            try response.body.write(to: URL(fileURLWithPath: path))
            say("wrote \(path)")
        } catch {
            fail("could not write \(path): \(error.localizedDescription)")
        }
    } else {
        FileHandle.standardOutput.write(response.body)
    }
    exit(0)
}

func blockCommand(_ route: String, _ arguments: [String]) -> Never {
    let runtime = requireProxy()
    let client = ControlClient(runtime: runtime)
    let response: ControlClient.Response?
    if route == "blocked" {
        response = client.request("blocked")
    } else {
        guard let host = arguments.first else { fail("\(route) needs a host") }
        response = client.request(route, query: ["host": host], method: "POST")
        if route == "block" {
            say("blocking \(host). This can break the agent: its requests to this host will fail.")
        }
    }
    guard let response, response.status == 200,
          let hosts = try? JSONDecoder().decode([String].self, from: response.body) else {
        fail("no answer from the proxy")
    }
    out(hosts.isEmpty ? "No hosts are blocked." : hosts.joined(separator: "\n"))
    exit(0)
}

func serveCommand(_ arguments: [String]) -> Never {
    let options = Options(arguments, valueOptions: ["--port"], flagOptions: [], stopAtFirstPositional: false)
    if let running = ProxyRuntime.running() {
        fail("a proxy is already running on 127.0.0.1:\(running.port) (pid \(running.pid))")
    }
    let preferred = options.values["--port"].flatMap { UInt16($0) } ?? Tattle.preferredPort
    do {
        let runtime = try ProxyRuntime()
        let info = try runtime.start(preferredPort: preferred)
        say("proxy listening on 127.0.0.1:\(info.port) (loopback only)")
        say("data folder: \(runtime.storage.directory.path)")
        say("known hosts: \(runtime.knownHosts.hosts.count) entries")
        say("stop with Ctrl-C")
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        var sources: [DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                runtime.stop()
                say("stopped")
                exit(0)
            }
            source.resume()
            sources.append(source)
        }
        withExtendedLifetime(sources) { dispatchMain() }
    } catch {
        fail("could not start the proxy: \(error)")
    }
}

// MARK: Entry

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else {
    out(usage)
    exit(0)
}
arguments.removeFirst()

switch command {
case "run": runCommand(arguments)
case "env": envCommand(arguments)
case "show": showCommand()
case "status": statusCommand(arguments)
case "receipt": receiptCommand(arguments)
case "block", "unblock", "blocked": blockCommand(command, arguments)
case "serve": serveCommand(arguments)
case "version", "--version", "-v": out("tattle \(Tattle.version)")
case "help", "--help", "-h": out(usage)
default:
    fail("unknown command \"\(command)\". Try `tattle help`.")
}
