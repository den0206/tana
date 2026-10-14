import AgentSweepCore
import AppKit
import Observation

struct RootEntry: Identifiable {
    enum Status: Equatable {
        case granted(detected: Bool)
        case needsReselect(String)
    }

    let id: UUID
    let agent: AgentID
    /// Resolved security-scoped URL. Kept in memory only.
    let url: URL?
    let status: Status
}

struct FolderNotice: Equatable {
    let isError: Bool
    let title: String
    let message: String
}

struct CleanupState {
    let id = UUID()
    enum Phase: Equatable {
        case preparing
        case reviewing
        case running
        case finished
    }

    let agents: [AgentID]
    var outsidePlanSafeFileCount = 0
    var plans: [AgentID: CleanupPlan] = [:]
    var groups: [CleanupGroup] { agents.flatMap { plans[$0]?.groups ?? [] } }
    var stopRequested = false
    /// The user accepted the risk of moving files that no rule describes.
    var unverifiedConfirmed = false
    var phase: Phase = .preparing
    var deselected: Set<CleanupGroup.ID> = []
    var outcomes: [CleanupUnit.ID: CleanupOutcome] = [:]

    var selectedGroups: [CleanupGroup] {
        groups.filter { !deselected.contains($0.id) }
    }

    var needsUnverifiedConfirmation: Bool {
        !unverifiedConfirmed && selectedGroups.contains(where: \.isUnverified)
    }

    /// Moved only if every unit moved; otherwise the first unit that did not.
    func outcome(of group: CleanupGroup) -> CleanupOutcome? {
        let results = group.units.compactMap { outcomes[$0.id] }
        guard !results.isEmpty else { return nil }
        return results.first { $0 != .moved } ?? (results.count == group.units.count ? .moved : nil)
    }
}

enum ScanState: Equatable {
    case idle
    case scanning(agents: Set<AgentID>, scannedItems: Int)
    case finished(ScanCompletion)
}

@Observable
final class AppModel {
    var selectedRoute: AppRoute? = .overview
    var folderFocusRequest = 0
    private(set) var lastScanAt: Date?
    var folderNotice: FolderNotice?

    private(set) var roots: [RootEntry] = []
    /// Agents whose standard folder exists. The Sandbox allows this metadata check before access
    /// is granted, but not listing (docs/FEASIBILITY.md §5).
    let foundBeforeGrant: Set<AgentID> = Set(
        AgentID.allCases.filter { agent in
            AgentFolders.standard(for: agent).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        })
    private(set) var scanState: ScanState = .idle
    /// Result of each agent's most recent scan. Missing means the agent has not been scanned.
    private(set) var lastCompletion: [AgentID: ScanCompletion] = [:]
    private(set) var results = ScanResultStore()
    var cleanup: CleanupState?
    /// Cleanup groups ticked in the agent lists. Cleared by every scan, because IDs belong to one scan.
    var cleanupSelection: Set<CleanupGroup.ID> = []
    /// Recent moves that can still be put back (design §48 D5). Paths only.
    private(set) var restoreBatches: [RestoreBatch]
    /// The last save of `restoreBatches` failed. The in-memory records are kept and not reloaded from disk.
    private(set) var restoreSaveFailed = false

    private let restoreStore = RestoreStore(
        fileURL: URL.applicationSupportDirectory.appending(path: "AgentSweep/restore.json"))
    private let bookmarks = BookmarkStore()
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private var cleanupTask: Task<Void, Never>?
    private var cleanupSession: CleanupBatchSession?

    init() {
        restoreBatches = restoreStore.load()
        reloadRoots()
    }

    func showFolders() {
        selectedRoute = .overview
        folderFocusRequest += 1
    }

    var isScanning: Bool { scanTask != nil }

    func isScanning(_ agent: AgentID) -> Bool {
        if case .scanning(let agents, _) = scanState { agents.contains(agent) } else { false }
    }

    func canScan(_ agent: AgentID) -> Bool {
        !isScanning && cleanup == nil && grantedRoots.contains { $0.agent == agent }
    }

    /// Roots that are accessible and recognized as the agent's data. Only these are scanned.
    var grantedRoots: [AuthorizedRoot] {
        roots.compactMap { entry in
            guard entry.status == .granted(detected: true), let url = entry.url else { return nil }
            return AuthorizedRoot(id: entry.id, agent: entry.agent, url: url)
        }
    }

    func roots(for agent: AgentID) -> [RootEntry] {
        roots.filter { $0.agent == agent }
    }

    // MARK: Folder access

    func addFolder(for agent: AgentID, replacing rootID: UUID? = nil) {
        guard cleanup == nil else { return }
        let candidate = AgentFolders.standard(for: agent)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Grant Access")
        if let candidate {
            panel.message =
                String(localized: "Select the “\(candidate.lastPathComponent)” folder in your home folder, then click Grant Access. Only this folder will be scanned.")
            // Open at the parent so the folder itself is visible and selectable.
            panel.directoryURL = candidate.deletingLastPathComponent()
        } else {
            panel.message = String(localized: "Select the \(agent.displayName) data folder. Only this folder will be scanned.")
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try bookmarks.add(
                url: url, agent: agent, existing: roots.filter { $0.id != rootID }.compactMap(\.url), replacing: rootID)
        } catch {
            folderNotice = FolderNotice(isError: true, title: String(localized: "Folder Not Added"), message: error.message)
            return
        }
        folderNotice = FolderNotice(
            isError: false, title: String(localized: "\(agent.displayName) Folder Added"),
            message: String(localized: "Access to \(RealHome.abbreviate(url)) was granted. Run a scan to see its storage."))
        invalidateResults()
        reloadRoots()
    }

    func removeRoot(_ id: UUID) {
        guard cleanup == nil else { return }
        do {
            try bookmarks.remove(id: id)
        } catch {
            folderNotice = FolderNotice(isError: true, title: String(localized: "Folder Not Removed"), message: error.message)
        }
        invalidateResults()
        reloadRoots()
    }

    private func reloadRoots() {
        roots = bookmarks.load().map { stored in
            switch bookmarks.resolve(stored) {
            case .success(let url):
                let access = ScopedAccess(urls: [url])
                defer { access.stop() }
                guard access.isAccessing(url) else {
                    return RootEntry(
                        id: stored.id, agent: stored.agent, url: nil,
                        status: .needsReselect(BookmarkError.accessDenied.message))
                }
                let detected = AgentProviders.all[stored.agent]?.detect(rootURL: url) ?? false
                return RootEntry(id: stored.id, agent: stored.agent, url: url, status: .granted(detected: detected))
            case .failure(let error):
                return RootEntry(id: stored.id, agent: stored.agent, url: nil, status: .needsReselect(error.message))
            }
        }
    }

    // MARK: Scan

    /// Rescans the given agents and replaces only their results.
    func startScan(agents: Set<AgentID> = Set(AgentID.allCases)) {
        guard scanTask == nil, cleanup == nil else { return }
        let targets = grantedRoots.filter { agents.contains($0.agent) }
        guard !targets.isEmpty else { return }
        let scope = Set(targets.map(\.agent))
        cleanupSelection = []
        results.removeAll(agents: scope)
        for agent in scope { lastCompletion[agent] = nil }

        let access = ScopedAccess(urls: targets.map(\.url))
        let accessible = targets.filter { access.isAccessing($0.url) }
        let inaccessible = targets.filter { !access.isAccessing($0.url) }.map {
            ScanStopReason.enumerationFailed(rootID: $0.id)
        }
        let session = ScanSession(roots: accessible, providers: AgentProviders.all)
        scanGeneration += 1
        let generation = scanGeneration
        scanState = .scanning(agents: scope, scannedItems: 0)
        scanTask = Task {
            // Scoped access must outlive the enumeration, so it is released only after `.finished`.
            defer {
                access.stop()
                // A discarded scan must not clear the task of the scan that replaced it.
                if generation == scanGeneration { scanTask = nil }
            }
            while true {
                let step = await session.next()
                guard generation == scanGeneration else { return }
                switch step {
                case .batch(let batch):
                    results.add(batch.artifacts)
                    scanState = .scanning(agents: scope, scannedItems: batch.scannedItems)
                case .finished(let completion):
                    let merged = Self.merge(completion, inaccessible)
                    scanState = .finished(merged)
                    for agent in scope { lastCompletion[agent] = merged }
                    lastScanAt = Date()
                    return
                }
            }
        }
    }

    private static func merge(_ completion: ScanCompletion, _ extra: [ScanStopReason]) -> ScanCompletion {
        guard !extra.isEmpty else { return completion }
        switch completion {
        case .complete: return .incomplete(extra)
        case .incomplete(let reasons): return .incomplete(reasons + extra)
        case .cancelled: return .cancelled
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    // MARK: Cleanup

    /// Every dedicated file shares its conversation or orphan bundle's activity state.
    func displaySafety(for artifact: Artifact) -> SafetyLevel {
        results.session(for: artifact)?.safety ?? artifact.effectiveSafety
    }

    /// Group this file moves in, if it can be ticked on its own.
    func cleanupGroupID(for artifact: Artifact) -> CleanupGroup.ID? {
        guard ![SafetyLevel.inUse, .protected].contains(displaySafety(for: artifact)) else { return nil }
        return CleanupPlanner.groupID(for: artifact, providers: AgentProviders.all)
    }

    /// Ticked groups that belong to the agent's folders.
    func cleanupSelection(for agent: AgentID) -> Set<CleanupGroup.ID> {
        let prefixes = grantedRoots.filter { $0.agent == agent }.map { $0.id.uuidString + "/" }
        return cleanupSelection.filter { id in prefixes.contains { id.hasPrefix($0) } }
    }

    /// Manual agent selection; unverified files only enter through explicit ticks.
    func reviewCleanup(for agent: AgentID) {
        prepareCleanup(agents: [agent], keepDays: nil)
    }

    /// Overview never inherits manual selections, especially unverified ones.
    func reviewSweep(keepDays: Int) {
        prepareCleanup(agents: AgentID.allCases, keepDays: max(1, keepDays))
    }

    private func prepareCleanup(agents: [AgentID], keepDays: Int?) {
        guard !isScanning, cleanup == nil else { return }
        let agents = agents.filter { lastCompletion[$0] != nil && canScan($0) }
        guard !agents.isEmpty else { return }
        let roots = grantedRoots.filter { agents.contains($0.agent) }
        let now = Date()
        var candidates: [AgentID: [Artifact]] = [:]
        var tickedByAgent: [AgentID: Set<CleanupGroup.ID>] = [:]
        for agent in agents {
            let ticked = keepDays == nil ? cleanupSelection(for: agent) : []
            tickedByAgent[agent] = ticked
            let sessions = results.sessions(agent: agent)
            // Summaries retain all bounded session transcripts, not just the 500 largest files.
            let transcripts = sessions.filter { session in
                guard session.safety == .review, let transcript = session.transcript else { return false }
                if let days = keepDays { return session.isOlder(thanDays: days, now: now) }
                return ticked.isEmpty || cleanupGroupID(for: transcript).map(ticked.contains) == true
            }.compactMap(\.transcript)
            let files = results.retainedItems.filter { artifact in
                guard artifact.agent == agent, !artifact.classification.isConversation,
                    let id = cleanupGroupID(for: artifact) else { return false }
                return keepDays != nil || ticked.isEmpty ? artifact.effectiveSafety == .safe : ticked.contains(id)
            }
            candidates[agent] = files + transcripts

        }
        let scanID = scanGeneration
        cleanup = CleanupState(agents: agents)
        let requestID = cleanup?.id
        let inputs = candidates
        let selections = tickedByAgent
        cleanupTask = Task {
            let access = ScopedAccess(urls: roots.map(\.url))
            defer { access.stop() }
            let accessible = roots.filter { access.isAccessing($0.url) }
            for agent in agents {
                if Task.isCancelled { return }
                let artifacts = inputs[agent] ?? []
                let agentRoots = accessible.filter { $0.agent == agent }
                let includeUnverified = keepDays == nil && !(selections[agent] ?? []).isEmpty
                let worker = Task.detached {
                    CleanupPlanner.plan(
                        artifacts: artifacts, roots: agentRoots, providers: AgentProviders.all, scanID: scanID,
                        includeUnverified: includeUnverified)
                }
                let plan = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, cleanup?.id == requestID, cleanup?.phase == .preparing else { return }
                cleanup?.plans[agent] = plan
                if keepDays != nil || (selections[agent] ?? []).isEmpty {
                    let eligible = results.fileTreeTotal(agent: agent, safeties: [.safe]).count
                    let covered = plan.groups.filter { !$0.isConversation && !$0.isUnverified }
                        .flatMap(\.units).reduce(0) { $0 + $1.fileCount }
                    cleanup?.outsidePlanSafeFileCount += max(0, eligible - covered)
                }
                for group in plan.groups where group.isConversation {
                    let selected: Bool
                    if let days = keepDays {
                        selected = group.modifiedAt.map { $0 < now.addingTimeInterval(-Double(days) * 86_400) } ?? false
                    } else {
                        selected = selections[agent]?.contains(group.id) == true
                    }
                    if !selected { cleanup?.deselected.insert(group.id) }
                }
            }
            cleanupTask = nil
            cleanup?.phase = .reviewing
        }
    }

    func runCleanup() {
        guard let state = cleanup, state.phase == .reviewing else { return }
        guard state.plans.values.allSatisfy({ $0.scanID == scanGeneration }) else {
            closeCleanup()
            return
        }
        let groupIDs = Set(state.selectedGroups.map(\.id))
        guard !groupIDs.isEmpty, !state.needsUnverifiedConfirmation else { return }
        let roots = grantedRoots.filter { state.agents.contains($0.agent) }
        cleanup?.phase = .running
        cleanupTask = Task {
            // Access stays open for all sequential agent runs, including cancellation and reporting.
            let access = ScopedAccess(urls: roots.map(\.url))
            let session = CleanupBatchSession(
                plans: state.plans, groupIDs: groupIDs, roots: roots.filter { access.isAccessing($0.url) },
                providers: AgentProviders.all, allowUnverified: state.unverifiedConfirmed)
            cleanupSession = session
            defer {
                access.stop()
                cleanupTask = nil
                cleanupSession = nil
            }
            if cleanup?.stopRequested == true { await session.cancel() }
            // Saved after every move, so a crash or quit mid-run still leaves a record of what moved.
            var batchIDs: [AgentID: UUID] = [:]
            while case .result(_, let unitID, let outcome) = await session.next() {
                cleanup?.outcomes[unitID] = outcome
                if outcome == .moved { recordTrashed(await session.trashed, batchIDs: &batchIDs) }
                if cleanup?.stopRequested == true { await session.cancel() }
            }
            cleanup?.phase = .finished
        }
    }

    private func recordTrashed(_ trashed: [AgentID: [TrashedItem]], batchIDs: inout [AgentID: UUID]) {
        for (agent, items) in trashed where !items.isEmpty {
            if let id = batchIDs[agent], let index = restoreBatches.firstIndex(where: { $0.id == id }) {
                restoreBatches[index].items = items
            } else {
                let batch = RestoreBatch(agent: agent, items: items)
                batchIDs[agent] = batch.id
                restoreBatches.insert(batch, at: 0)
            }
        }
        saveRestoreBatches()
    }

    // MARK: Restore

    /// Puts one moved group back. Returns a message when nothing, or not everything, was restored.
    func restore(groupID: String, in batchID: UUID) -> String? {
        guard !isScanning, cleanup == nil, let index = restoreBatches.firstIndex(where: { $0.id == batchID })
        else { return String(localized: "Wait for the current scan or cleanup to finish.") }
        let batch = restoreBatches[index]
        let items = batch.items.filter { $0.groupID == groupID }
        guard !items.isEmpty else { return String(localized: "This item is no longer in the restore record.") }
        guard let root = grantedRoots.first(where: { $0.id == items.first?.rootID }) else {
            return String(localized: "The folder these items came from is no longer granted. Put them back from the Trash in Finder.")
        }
        let access = ScopedAccess(urls: [root.url])
        defer { access.stop() }
        guard access.isAccessing(root.url) else { return BookmarkError.accessDenied.message }
        if let failure = Restorer.restore(items, root: root) { return failure.message }

        restoreBatches[index].items.removeAll { $0.groupID == groupID }
        saveRestoreBatches()
        startScan(agents: [batch.agent])
        return nil
    }

    func refreshRestoreRecords() {
        guard cleanup == nil, !restoreSaveFailed else { return }
        restoreBatches = restoreStore.load()
    }

    func clearRestoreRecords() {
        guard !isScanning, cleanup == nil else { return }
        restoreBatches = []
        restoreSaveFailed = false
        restoreStore.clear()
    }

    private func saveRestoreBatches() {
        do {
            try restoreStore.save(restoreBatches)
            restoreSaveFailed = false
            restoreBatches = restoreStore.load()
        } catch {
            // Reloading would drop the records just made; keep them for this launch.
            restoreSaveFailed = true
        }
    }

    /// Stops after the current move. Finished moves stay in the Trash (design §20).
    func stopCleanup() {
        guard cleanup?.phase == .running else { return }
        cleanup?.stopRequested = true
        if let session = cleanupSession { Task { await session.cancel() } }
    }

    /// Closes the review. After a run the agent is rescanned, because the old results no longer match.
    func closeCleanup() {
        guard let state = cleanup, state.phase != .running else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        cleanup = nil
        if state.phase == .finished {
            let attempted = Set(state.selectedGroups.filter { group in
                group.units.contains { unit in
                    guard let outcome = state.outcomes[unit.id] else { return false }
                    return outcome != .notAttempted
                }
            }.map { $0.units[0].agent })
            startScan(agents: attempted)
        }
    }

    /// Root changes invalidate results and selection (design §23). A running scan is cancelled
    /// and its remaining batches are discarded by the generation check.
    private func invalidateResults() {
        if cleanup?.phase != .running {
            cleanupTask?.cancel()
            cleanup = nil
        }
        scanTask?.cancel()
        // The cancelled task finishes on its own; dropping it now keeps isScanning in step with scanState.
        scanTask = nil
        scanGeneration += 1
        cleanupSelection = []
        results = ScanResultStore()
        lastCompletion = [:]
        lastScanAt = nil
        scanState = .idle
    }
}
