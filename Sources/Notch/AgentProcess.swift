import Darwin

/// Finds the agent that launched a hook, so the app can tell when it has quit or crashed.
enum AgentProcess {
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]

    /// The nearest ancestor that isn't a shell.
    static func current() -> Int32? {
        var pid = getppid()
        for _ in 0..<6 {
            guard pid > 1, let info = info(pid) else { return nil }
            if !shells.contains(info.name) { return pid }
            pid = info.parent
        }
        return nil
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private static func info(_ pid: Int32) -> (name: String, parent: Int32)? {
        var process = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &process, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: process.kp_proc.p_comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return (name, process.kp_eproc.e_ppid)
    }
}
