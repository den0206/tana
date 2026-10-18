import TanaCore
import Darwin
import Foundation

/// `Tana --sandbox-probe` prints what the signed Sandbox build can observe, then exits.
/// Used for design §45 "Sandbox / access". Prints counts and errno values only, never file contents.
enum SandboxProbe {
    static func run() {
        let containerHome = NSHomeDirectory()
        let realHome = RealHome.url
        report("sandboxed", "\(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)")
        report("homeIsContainer", "\(containerHome != realHome.path)")

        for name in AgentID.allCases.compactMap({ AgentProviders.all[$0] }).flatMap({ $0.defaultRootCandidates(homeDirectory: realHome) }).map(\.lastPathComponent) {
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

    /// `Tana --sandbox-probe-trash` checks that the Sandbox can move an item to the Trash and put
    /// it back, in this launch and in a later one (design §48 verification 5). It only ever touches a
    /// synthetic `tana-probe-*` folder it creates in the first granted root. Run it twice: the
    /// first launch leaves the folder in the Trash, the second restores it. Remove the folder afterwards.
    static func runTrash() {
        let store = BookmarkStore()
        let pending = URL.applicationSupportDirectory.appending(path: "Tana/probe-restore.json")
        guard let stored = store.load().first, case .success(let url) = store.resolve(stored) else {
            report("trashProbe", "no granted root")
            return
        }
        let access = ScopedAccess(urls: [url])
        defer { access.stop() }
        guard access.isAccessing(url) else {
            report("trashProbe", "access denied")
            return
        }
        let root = AuthorizedRoot(id: stored.id, agent: stored.agent, url: url)

        if let data = try? Data(contentsOf: pending), let item = try? JSONDecoder().decode(TrashedItem.self, from: data) {
            let failure = Restorer.restore([item], root: root)
            report("trashProbe.restoreAfterRelaunch", failure.map { "failed: \($0.message)" } ?? "ok")
            try? FileManager.default.removeItem(at: pending)
            return
        }

        let name = "tana-probe-\(UUID().uuidString)"
        let folder = url.appending(path: name, directoryHint: .isDirectory)
        func trash() -> TrashedItem? {
            do {
                guard let destination = try TrashService.moveToTrash(folder) else {
                    report("trashProbe.trash", "moved, but no Trash location was returned")
                    return nil
                }
                report("trashProbe.trash", "ok, inUserTrash=\(destination.path.hasPrefix(RealHome.url.appending(path: ".Trash").path))")
                return TrashedItem(groupID: name, rootID: root.id, relativePath: name, trashPath: destination.path, sizeBytes: 5)
            } catch {
                report("trashProbe.trash", "failed: \(error.localizedDescription)")
                return nil
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data("probe".utf8).write(to: folder.appending(path: "probe.txt"))
        } catch {
            report("trashProbe.create", "failed: \(error.localizedDescription)")
            return
        }
        guard let first = trash() else { return }
        let failure = Restorer.restore([first], root: root)
        report("trashProbe.restoreSameLaunch", failure.map { "failed: \($0.message)" } ?? "ok")
        guard failure == nil, let second = trash(), let data = try? JSONEncoder().encode(second) else { return }
        try? FileManager.default.createDirectory(at: pending.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: pending)
        report("trashProbe", "left in the Trash; run again to test restore after relaunch")
    }

    /// `Tana --scan-probe [N]` scans the granted roots the way the app does and prints time, entries and
    /// peak RSS (design §45 resources). With N, it first scans a synthetic Claude tree of N files in
    /// the app container (10,000 conversations, the rest cache files), then removes it.
    static func runScan() {
        let args = CommandLine.arguments
        let count = args.firstIndex(of: "--scan-probe").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }
        report("scanProbe.baselineRSS", megabytes(peakRSS()))
        if let count {
            let root = URL.temporaryDirectory.appending(path: "tana-scan-probe/.claude", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
            do {
                try makeSyntheticTree(at: root, files: count)
            } catch {
                report("scanProbe.synthetic", "create failed: \(error.localizedDescription)")
                return
            }
            scan([AuthorizedRoot(id: UUID(), agent: .claudeCode, url: root)], label: "synthetic\(count)")
        }

        let store = BookmarkStore()
        let roots = store.load().compactMap { stored -> AuthorizedRoot? in
            guard case .success(let url) = store.resolve(stored) else { return nil }
            return AuthorizedRoot(id: stored.id, agent: stored.agent, url: url)
        }
        let access = ScopedAccess(urls: roots.map(\.url))
        defer { access.stop() }
        let granted = roots.filter { access.isAccessing($0.url) }
        if !granted.isEmpty { scan(granted, label: "granted") }
    }

    private static func scan(_ roots: [AuthorizedRoot], label: String) {
        let start = ContinuousClock.now
        let done = DispatchSemaphore(value: 0)
        // ponytail: blocks the launching thread; fine for a DEBUG probe that exits afterwards.
        Task.detached {
            let session = ScanSession(roots: roots, providers: AgentProviders.all)
            var results = ScanResultStore()
            var scanned = 0
            while true {
                switch await session.next() {
                case .batch(let batch):
                    results.add(batch.artifacts)
                    scanned = batch.scannedItems
                case .finished(let completion):
                    let sessions = AgentID.allCases.reduce(0) { $0 + results.sessions(agent: $1).count }
                    report("scanProbe.\(label)", "entries=\(scanned) aggregated=\(results.aggregatedCount) "
                        + "listed=\(results.aggregatedCount - results.omittedItemCount) sessions=\(sessions) completion=\(completion)")
                    done.signal()
                    return
                }
            }
        }
        done.wait()
        report("scanProbe.\(label).seconds", String(format: "%.2f", (ContinuousClock.now - start) / .seconds(1)))
        report("scanProbe.\(label).peakRSS", megabytes(peakRSS()))
    }

    private static func makeSyntheticTree(at root: URL, files: Int) throws {
        let manager = FileManager.default
        let line = Data(#"{"type":"user","cwd":"/Users/sample/project","message":{"role":"user","content":"probe"}}"# .utf8 + [10])
        let conversations = min(files, ResourceLimits.maxSessions)
        // One pool per folder, or the creation itself dominates the peak RSS being measured.
        for start in stride(from: 0, to: files, by: 1_000) {
            try autoreleasepool {
                let dir = start < conversations
                    ? root.appending(path: "projects/-p\(start / 1_000)", directoryHint: .isDirectory)
                    : root.appending(path: "cache/d\(start / 1_000)", directoryHint: .isDirectory)
                try manager.createDirectory(at: dir, withIntermediateDirectories: true)
                for i in start..<min(start + 1_000, files) {
                    let name = i < conversations ? UUID().uuidString.lowercased() + ".jsonl" : "f\(i)"
                    guard manager.createFile(atPath: dir.appending(path: name).path, contents: line) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }
        }
        report("scanProbe.afterCreateRSS", megabytes(peakRSS()))
    }

    private static func peakRSS() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss  // bytes on macOS
    }

    private static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1fMB", Double(bytes) / 1_048_576)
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

    nonisolated private static func report(_ key: String, _ value: String) {
        print("\(key): \(value)")
    }
}
