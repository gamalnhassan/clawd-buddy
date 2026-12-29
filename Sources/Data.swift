import AppKit

let home = FileManager.default.homeDirectoryForCurrentUser
let claudeDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
    ?? home.appendingPathComponent(".claude")
let dataDir = home.appendingPathComponent(".clawd-buddy")
let statusDir = dataDir.appendingPathComponent("status")

typealias JSON = [String: Any]

func readJSON(_ url: URL) -> JSON? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? JSON
}

func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

// MARK: - Statusline capture

/// Runs as Claude Code's statusLine command: keeps the few fields the panel
/// needs and prints nothing, so no status line shows up in the terminal.
func captureStatusline() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let json = (try? JSONSerialization.jsonObject(with: input)) as? JSON,
          let id = json["session_id"] as? String, UUID(uuidString: id) != nil else { return }
    var out: JSON = ["captured_at": Date().timeIntervalSince1970]
    for key in ["model", "context_window", "cost", "rate_limits"] {
        if let value = json[key], !(value is NSNull) { out[key] = value }
    }
    try? FileManager.default.createDirectory(at: statusDir, withIntermediateDirectories: true)
    if let data = try? JSONSerialization.data(withJSONObject: out) {
        try? data.write(to: statusDir.appendingPathComponent("\(id).json"), options: .atomic)
    }
}

// MARK: - Model

struct Session: Identifiable {
    let id: String
    let name: String
    let project: String
    let state: String // busy, waiting, idle, shell
    let since: Date
    let pane: String?
    let isBackground: Bool
    var pid: pid_t = 0
    var app: NSRunningApplication? // the terminal or editor it runs in
    var model: String?
    var contextPercent: Double?
    var contextTokens: Double?
    var cost: Double?

    var canOpen: Bool { pane != nil || app != nil }
    var rank: Int { state == "waiting" ? 0 : state == "busy" ? 1 : 2 }
}

struct Limit: Identifiable {
    let id: String
    let percent: Double
    let resetsAt: Date
}

struct Limits {
    var windows: [Limit] = []
    var capturedAt: Date?
}

let bootTime: Date = {
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    sysctlbyname("kern.boottime", &tv, &size, nil, 0)
    return Date(timeIntervalSince1970: Double(tv.tv_sec))
}()

// MARK: - Loading

/// Live sessions from Claude Code's own <pid>.json files. Crashed sessions leave
/// theirs behind, hence the process and boot time checks.
func loadSessions() -> [Session] {
    let dir = claudeDir.appendingPathComponent("sessions")
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    let live: [JSON] = files.filter { $0.pathExtension == "json" }.compactMap { url in
        guard let json = readJSON(url), let pid = number(json["pid"]),
              kill(pid_t(pid), 0) == 0 || errno == EPERM,
              let started = number(json["startedAt"]), started / 1000 > bootTime.timeIntervalSince1970,
              json["spare"] as? Bool != true else { return nil }
        return json
    }
    // A backgrounded session keeps its old terminal open: count it once, but
    // remember which terminal it belongs to.
    let jobs = Set(live.compactMap { $0["jobId"] as? String })
    var terminals: [String: String] = [:]
    for json in live {
        if let job = json["parkedJobId"] as? String, let tmux = json["tmux"] as? String { terminals[job] = tmux }
    }
    return live.compactMap { json -> Session? in
        if let job = json["parkedJobId"] as? String, jobs.contains(job) { return nil }
        guard let id = json["sessionId"] as? String else { return nil }
        let project = ((json["cwd"] as? String ?? "") as NSString).lastPathComponent
        let tmux = json["tmux"] as? String ?? (json["jobId"] as? String).flatMap { terminals[$0] }
        let pane = tmux?.components(separatedBy: ".").last
            .flatMap { $0.range(of: "^%[0-9]+$", options: .regularExpression) != nil ? $0 : nil }
        let since = number(json["statusUpdatedAt"]) ?? number(json["startedAt"]) ?? 0
        return Session(id: id, name: json["name"] as? String ?? project, project: project,
                       state: json["status"] as? String ?? "idle",
                       since: Date(timeIntervalSince1970: since / 1000),
                       pane: pane, isBackground: json["kind"] as? String == "bg",
                       pid: pid_t(number(json["pid"]) ?? 0))
    }
    .sorted { ($0.rank, -$0.since.timeIntervalSince1970) < ($1.rank, -$1.since.timeIntervalSince1970) }
}

/// Model, context and cost. Only needed while the panel is open.
func addDetails(_ session: Session) -> Session {
    var s = session
    s.app = hostApp(of: s.pid)
    if let json = readJSON(statusDir.appendingPathComponent("\(s.id).json")) {
        s.model = (json["model"] as? JSON)?["display_name"] as? String
        let context = json["context_window"] as? JSON
        s.contextPercent = number(context?["used_percentage"])
        s.contextTokens = number(context?["total_input_tokens"])
        s.cost = number((json["cost"] as? JSON)?["total_cost_usd"])
    }
    if s.model == nil || s.contextTokens == nil, let last = lastUsage(s.id) {
        s.model = s.model ?? last.model
        s.contextTokens = last.tokens
    }
    return s
}

/// Fallback for sessions the statusline hasn't reported on: the last main-thread
/// reply in the transcript. Reads only the end of the file.
private func lastUsage(_ id: String) -> (model: String, tokens: Double)? {
    let projects = claudeDir.appendingPathComponent("projects")
    let dirs = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
    guard let url = dirs.lazy.map({ $0.appendingPathComponent("\(id).jsonl") })
            .first(where: { FileManager.default.fileExists(atPath: $0.path) }),
          let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    try? handle.seek(toOffset: size > 512_000 ? size - 512_000 : 0)
    guard let data = try? handle.readToEnd() else { return nil }
    let marker = Data("\"usage\"".utf8)
    for line in data.split(separator: 10).reversed() where line.range(of: marker) != nil {
        guard let json = (try? JSONSerialization.jsonObject(with: line)) as? JSON,
              json["type"] as? String == "assistant", json["isSidechain"] as? Bool != true,
              let message = json["message"] as? JSON, let usage = message["usage"] as? JSON,
              let model = message["model"] as? String, model != "<synthetic>" else { continue }
        let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .compactMap { number(usage[$0]) }.reduce(0, +)
        return (prettyModel(model), tokens)
    }
    return nil
}

/// claude-opus-5-6 -> Opus 5.6
func prettyModel(_ id: String) -> String {
    let parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
    guard let family = parts.first else { return id }
    let version = parts.dropFirst().filter { $0.count < 3 && Int($0) != nil }.joined(separator: ".")
    return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
}

/// Limits are per account, but idle sessions keep re-reporting old numbers. Usage
/// only grows within a window, so the highest value of the latest window is current.
func loadLimits() -> Limits {
    let files = (try? FileManager.default.contentsOfDirectory(at: statusDir, includingPropertiesForKeys: nil)) ?? []
    let reports = files.filter { $0.pathExtension == "json" }.compactMap(readJSON)
    var limits = Limits()
    for (key, title) in [("five_hour", "5 hours"), ("seven_day", "7 days"), ("spend_limit", "Spend")] {
        let found = reports.compactMap { report -> (percent: Double, reset: Double, at: Double)? in
            guard let window = (report["rate_limits"] as? JSON)?[key] as? JSON,
                  let percent = number(window["used_percentage"]), let reset = number(window["resets_at"]) else { return nil }
            return (percent, reset, number(report["captured_at"]) ?? 0)
        }
        guard let latest = found.map(\.reset).max(),
              let best = found.filter({ latest - $0.reset < 60 }).max(by: { ($0.percent, $0.at) < ($1.percent, $1.at) })
        else { continue }
        limits.windows.append(Limit(id: title, percent: best.percent, resetsAt: Date(timeIntervalSince1970: best.reset)))
        let at = Date(timeIntervalSince1970: best.at)
        limits.capturedAt = max(limits.capturedAt ?? at, at)
    }
    return limits
}

/// Reports of sessions that ended long ago.
func pruneReports() {
    let files = (try? FileManager.default.contentsOfDirectory(at: statusDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in files where file.pathExtension == "json" {
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modified, modified.timeIntervalSinceNow < -14 * 86400 { try? FileManager.default.removeItem(at: file) }
    }
}
