import Foundation
import RemapperCore

// The `perch` tool: talks to the running Perch app (see docs/perch-automation.md).
//   perch keep-awake on --minutes 30      perch focus-dim toggle      perch set scroll.direction natural
//   perch get scroll.smooth               perch action snapLeft       perch state     perch commands     perch ping
// Exit codes: 0 ok, 1 refused or failed, 2 bad usage, 3 Perch is not running, 4 not authorised.

let usage = """
usage: perch <feature> <verb> [--name value ...]
       perch set <setting> <value> | get <setting> | action <id> | macro <name> | workspace run <name>
       perch state | commands | ping        (add --json for the raw reply, --launch to start Perch first)
features: \(Automation.toggles.joined(separator: ", ")) (verbs on, off, toggle), and perch (pause, resume, toggle)
"""

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

struct Discovery: Decodable { var port: Int; var token: String; var pid: Int }

func discoveryURL() -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TrackballRemapper/automation.json")
}

func readDiscovery() -> Discovery? {
    guard let data = try? Data(contentsOf: discoveryURL()), let d = try? JSONDecoder().decode(Discovery.self, from: data) else { return nil }
    return kill(pid_t(d.pid), 0) == 0 ? d : nil          // a file left by a Perch that is no longer running does not count
}

func launchPerch() {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-b", "com.paulomalley.TrackballRemapper"]
    try? p.run(); p.waitUntilExit()
}

let arguments = Array(CommandLine.arguments.dropFirst())
let wantJSON = arguments.contains("--json"), wantLaunch = arguments.contains("--launch")
let words = arguments.filter { $0 != "--json" && $0 != "--launch" }
if words.isEmpty || words.first == "help" || words.first == "--help" || words.first == "-h" { print(usage); exit(words.isEmpty ? 2 : 0) }

var discovery = readDiscovery()
if discovery == nil && wantLaunch {
    launchPerch()
    for _ in 0..<40 { if let d = readDiscovery() { discovery = d; break }; Thread.sleep(forTimeInterval: 0.25) }
}
guard let found = discovery else { fail("Perch is not running (or automation is switched off in Settings).", 3) }

func send(_ method: String, _ path: String, body: Data? = nil, auth: Bool = true) -> (Int, Data) {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(found.port)\(path)")!, timeoutInterval: 15)
    request.httpMethod = method
    if auth { request.setValue("Bearer \(found.token)", forHTTPHeaderField: "Authorization") }
    if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: (Int, Data) = (0, Data())
    URLSession.shared.dataTask(with: request) { data, response, _ in
        result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data()); sem.signal()
    }.resume()
    sem.wait()
    if result.0 == 0 { fail("Perch did not answer.", 3) }
    return result
}

func pretty(_ data: Data) -> String {
    guard let object = try? JSONSerialization.jsonObject(with: data), let out = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return String(decoding: data, as: UTF8.self) }
    return String(decoding: out, as: UTF8.self)
}

switch words[0].lowercased() {
case "ping":
    let (_, data) = send("GET", "/ping", auth: false)
    print(wantJSON ? pretty(data) : "Perch is running (\(String(decoding: data, as: UTF8.self)))")
case "state":
    let (status, data) = send("GET", "/v1/state")
    if status == 401 { fail("Not authorised.", 4) }
    print(pretty(data))
case "commands":
    let (status, data) = send("GET", "/v1/commands")
    if status == 401 { fail("Not authorised.", 4) }
    if wantJSON { print(pretty(data)) } else if let list = try? JSONDecoder().decode([AutomationCommandInfo].self, from: data) {
        for c in list { print("\(c.id.padding(toLength: 22, withPad: " ", startingAt: 0)) \(c.safety == .guarded ? "[guarded] " : "")\(c.summary)") }
    }
default:
    guard let invocation = Automation.fromArguments(words) else { fail(usage, 2) }
    let body: [String: Any] = ["command": invocation.command, "args": invocation.args.mapValues { v -> Any in
        switch v { case .string(let s): return s; case .number(let n): return n; case .bool(let b): return b; default: return NSNull() } }]
    let (status, data) = send("POST", "/v1/command", body: try! JSONSerialization.data(withJSONObject: body))
    let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    if status == 401 { fail("Not authorised.", 4) }
    if wantJSON { print(pretty(data)); exit(status == 200 && (object["ok"] as? Bool) == true ? 0 : 1) }
    if (object["ok"] as? Bool) == true {
        if invocation.command == "setting.get", let v = object["value"] { print(CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID() ? ((v as? Bool) == true ? "true" : "false") : "\(v)") } else { print(object["message"] as? String ?? "ok") }
    } else {
        fail(object["error"] as? String ?? "Perch refused that (status \(status)).", status == 400 ? 2 : 1)
    }
}
