import AgentSweepCore
import Darwin
import Foundation

/// `AgentSweep --sandbox-probe` prints what the signed Sandbox build can observe, then exits.
/// Used for design §45 "Sandbox / access". Prints counts and errno values only, never file contents.
enum SandboxProbe {
    static func run() {
        let containerHome = NSHomeDirectory()
        let realHome = RealHome.url
        report("sandboxed", "\(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)")
        report("homeIsContainer", "\(containerHome != realHome.path)")

        for name in [".claude", ".codex"] {
            let path = realHome.appending(path: name).path
            var st = stat()
            let result = lstat(path, &st) == 0 ? "ok" : "errno=\(errno)"
            report("preGrant.lstat ~/\(name)", result)
            report("preGrant.fileExists ~/\(name)", "\(FileManager.default.fileExists(atPath: path))")
            let listing = (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
            report("preGrant.list ~/\(name)", "\(listing)")
        }

        let store = BookmarkStore()
        let stored = store.load()
        report("bookmarks", "\(stored.count)")
        for root in stored {
            let label = "bookmark.\(root.agent.rawValue)"
            switch store.resolve(root) {
            case .failure(let error):
                report(label, "resolve-failed \(error)")
            case .success(let url):
                let access = ScopedAccess(urls: [url])
                defer { access.stop() }
                report(label + ".access", "\(access.isAccessing(url))")
                report(label + ".detected", "\(AgentProviders.all[root.agent]?.detect(rootURL: url) ?? false)")
                let entries = (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.count
                report(label + ".topLevelEntries", entries.map(String.init) ?? "unreadable")
                if root.agent == .codex { reportLocks(in: url, label: label) }
            }
        }
    }

    private static func reportLocks(in root: URL, label: String) {
        let dir = root.appending(path: "thread-writer-locks")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var states: [LockState: Int] = [:]
        for name in names where name.hasSuffix(".lock") && !name.hasPrefix(".") {
            states[ActivityProbe.lockState(path: dir.appending(path: name).path), default: 0] += 1
        }
        report(
            label + ".threadLocks",
            "locked=\(states[.locked] ?? 0) unlocked=\(states[.unlocked] ?? 0) unavailable=\(states[.unavailable] ?? 0)"
        )
    }

    private static func report(_ key: String, _ value: String) {
        print("\(key): \(value)")
    }
}
