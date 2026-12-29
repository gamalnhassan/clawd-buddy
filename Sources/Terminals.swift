import AppKit

let terminals = [
    "com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2", "com.github.wez.wezterm",
    "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "dev.warp.Warp-Stable", "co.zeit.hyper",
    "org.tabby", "com.raphaelamorim.rio",
]

/// The app a process runs in: the nearest parent process that is a normal app.
func hostApp(of pid: pid_t) -> NSRunningApplication? {
    var pid = pid
    for _ in 0..<32 where pid > 1 {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        // iTerm2 keeps its shells in a separate server process.
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if name.hasPrefix("iTermServer") {
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.googlecode.iterm2").first
        }
        pid = info.kp_eproc.e_ppid
    }
    return nil
}

/// The tmux client used last: the one to switch, and the process to find its terminal by.
struct TmuxClient {
    let name: String
    let pid: pid_t

    static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]
        .first(where: FileManager.default.isExecutableFile)

    @discardableResult
    static func run(_ arguments: [String]) -> String? {
        guard let tmux else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tmux)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    static func latest() -> TmuxClient? {
        let clients = (run(["list-clients", "-F", "#{client_activity} #{client_pid} #{client_name}"]) ?? "")
            .split(separator: "\n").compactMap { line -> (at: Int, client: TmuxClient)? in
                let parts = line.split(separator: " ", maxSplits: 2)
                guard parts.count == 3, let at = Int(parts[0]), let pid = pid_t(parts[1]) else { return nil }
                return (at, TmuxClient(name: String(parts[2]), pid: pid))
            }
        return clients.max { $0.at < $1.at }?.client
    }
}
