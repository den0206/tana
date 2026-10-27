import TanaCore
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
        CleanupGroup.outcome(of: group, in: outcomes)
    }
}

enum ScanState: Equatable {
    case idle
    case scanning(agents: Set<AgentID>, scannedItems: Int)
    case finished(ScanCompletion)
}

@Observable
final class AppModel {
    var onboarding = OnboardingState(completed: true, hasSavedFolders: false)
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
    /// Cleanup groups ticked in the agent lists. A scan clears the ticks of the agents it rescans only.
    var cleanupSelection: Set<CleanupGroup.ID> = []
    /// Recent moves that can still be put back (design §48 D5). Paths only.
    private(set) var restoreBatches: [RestoreBatch]
    /// The last save of `restoreBatches` failed. The in-memory records are kept and not reloaded from disk.
    private(set) var restoreSaveFailed = false

    private let restoreStore = RestoreStore(
        fileURL: URL.applicationSupportDirectory.appending(path: "Tana/restore.json"))
    /// Aggregates of past cleanups, newest first (design §38). No paths.
    private(set) var history: [CleanupHistoryEntry]
    private let historyStore = CleanupHistoryStore(
        fileURL: URL.applicationSupportDirectory.appending(path: "History/cleanup-history.json"))
    private let bookmarks = BookmarkStore()
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private var cleanupTask: Task<Void, Never>?
    private var cleanupSession: CleanupBatchSession?

    init() {
        restoreBatches = restoreStore.load()
        history = historyStore.load()
        reloadRoots()
        // Existing users must not re-enter setup after they remove their last folder.
        if !roots.isEmpty { UserDefaults.standard.set(true, forKey: "onboardingCompleted") }
        onboarding = OnboardingState(
            completed: UserDefaults.standard.bool(forKey: "onboardingCompleted"), hasSavedFolders: !roots.isEmpty)
        // Off by default. Only granted roots are scanned, so agents without a folder are skipped.
        if onboarding.step == nil, UserDefaults.standard.bool(forKey: AppModel.scanOnLaunchKey) { startScan() }
    }

    static let scanOnLaunchKey = "scanOnLaunch"

    func showOnboarding() {
        guard !isScanning, cleanup == nil else { return }
        onboarding.restart()
    }

    func completeOnboarding(startScan: Bool) {
        guard onboarding.step != nil else { return }
        if startScan {
            guard onboarding.step == .ready, !grantedRoots.isEmpty else { return }
        }
        UserDefaults.standard.set(true, forKey: "onboardingCompleted")
        onboarding.finish()
        selectedRoute = .overview
        if startScan { self.startScan() }
    }

    func showFolders() {
        onboarding.showFolders()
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

    /// The agent's optional standard folders, with the root added for each, if any.
    func optionalFolders(for agent: AgentID) -> [(folder: URL, root: RootEntry?)] {
        let roots = roots(for: agent)
        return AgentFolders.optional(for: agent).map { folder in
            (folder, roots.first { $0.url.map(RealHome.abbreviate) == RealHome.abbreviate(folder) })
        }
    }

    // MARK: Folder access

    @discardableResult
    func addFolder(
        for agent: AgentID, at folder: URL? = nil, replacing rootID: UUID? = nil, showsNotice: Bool = true
    ) -> FolderNotice? {
        guard cleanup == nil else { return nil }
        let candidate = folder ?? AgentFolders.standard(for: agent)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Grant Access")
        if let candidate, candidate.deletingLastPathComponent().standardizedFileURL != RealHome.url.standardizedFileURL {
            panel.message =
                String(localized: "Select the “\(candidate.lastPathComponent)” folder, then click Grant Access. Only this folder will be scanned.")
            panel.directoryURL = candidate.deletingLastPathComponent()
        } else if let candidate {
            panel.message =
                String(localized: "Select the “\(candidate.lastPathComponent)” folder in your home folder, then click Grant Access. Only this folder will be scanned.")
            // Open at the parent so the folder itself is visible and selectable.
            panel.directoryURL = candidate.deletingLastPathComponent()
        } else {
            panel.message = String(localized: "Select the \(agent.displayName) data folder. Only this folder will be scanned.")
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        do {
            try bookmarks.add(
                url: url, agent: agent, existing: roots.filter { $0.id != rootID }.compactMap(\.url), replacing: rootID)
        } catch {
            let notice = FolderNotice(isError: true, title: String(localized: "Folder Not Added"), message: error.message)
            if showsNotice { folderNotice = notice }
            return notice
        }
        let notice = FolderNotice(
            isError: false, title: String(localized: "\(agent.displayName) Folder Added"),
            message: String(localized: "Access to \(RealHome.abbreviate(url)) was granted. Run a scan to see its storage."))
        invalidateResults()
        reloadRoots()
        if showsNotice { folderNotice = notice }
        return notice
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
        let rescanned = grantedRoots.filter { scope.contains($0.agent) }.map { $0.id.uuidString + "/" }
        cleanupSelection = cleanupSelection.filter { id in !rescanned.contains { id.hasPrefix($0) } }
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

    func displaySafety(for artifact: Artifact) -> SafetyLevel {
        results.displaySafety(for: artifact)
    }

    func cleanupGroupID(for artifact: Artifact) -> CleanupGroup.ID? {
        results.cleanupGroupID(for: artifact, providers: AgentProviders.all)
    }

    /// Ticked groups that belong to the agent's folders.
    func cleanupSelection(for agent: AgentID) -> Set<CleanupGroup.ID> {
        let prefixes = grantedRoots.filter { $0.agent == agent }.map { $0.id.uuidString + "/" }
        return cleanupSelection.filter { id in prefixes.contains { id.hasPrefix($0) } }
    }

    /// Manual agent selection; unverified files only enter through explicit ticks.
    func reviewCleanup(for agent: AgentID) {
        prepareCleanup(agents: [agent], sweepDays: nil)
    }

    /// Overview never inherits manual selections, especially unverified ones.
    func reviewSweep(keepDays: Int) {
        prepareCleanup(agents: AgentID.allCases, sweepDays: max(1, keepDays))
    }

    /// `sweepDays` is the Overview's kept days; nil is the agent page's manual selection.
    private func prepareCleanup(agents: [AgentID], sweepDays: Int?) {
        guard !isScanning, cleanup == nil else { return }
        let agents = agents.filter { lastCompletion[$0] != nil && canScan($0) }
        guard !agents.isEmpty else { return }
        let roots = grantedRoots.filter { agents.contains($0.agent) }
        let now = Date()
        var candidates: [AgentID: [Artifact]] = [:]
        var selections: [AgentID: CleanupSelection] = [:]
        for agent in agents {
            let selection = CleanupSelection(
                mode: sweepDays.map { .sweep(keepDays: $0) } ?? .manual(ticked: cleanupSelection(for: agent)), now: now)
            selections[agent] = selection
            candidates[agent] = selection.candidates(agent: agent, store: results, providers: AgentProviders.all)
        }
        let scanID = scanGeneration
        cleanup = CleanupState(agents: agents)
        let requestID = cleanup?.id
        let inputs = candidates
        let plannedSelections = selections
        cleanupTask = Task {
            let access = ScopedAccess(urls: roots.map(\.url))
            defer { access.stop() }
            let accessible = roots.filter { access.isAccessing($0.url) }
            for agent in agents {
                if Task.isCancelled { return }
                let artifacts = inputs[agent] ?? []
                let agentRoots = accessible.filter { $0.agent == agent }
                guard let selection = plannedSelections[agent] else { continue }
                let worker = Task.detached {
                    CleanupPlanner.plan(
                        artifacts: artifacts, roots: agentRoots, providers: AgentProviders.all, scanID: scanID,
                        includeUnverified: selection.includesUnverified, plansLast: selection.plansLast)
                }
                let plan = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, cleanup?.id == requestID, cleanup?.phase == .preparing else { return }
                cleanup?.plans[agent] = plan
                if selection.coversAllSafeItems {
                    let eligible = results.fileTreeTotal(agent: agent, safeties: [.safe]).count
                    let covered = plan.groups.filter { !$0.isConversation && !$0.isUnverified }
                        .flatMap(\.units).reduce(0) { $0 + $1.fileCount }
                    cleanup?.outsidePlanSafeFileCount += max(0, eligible - covered)
                }
                cleanup?.deselected.formUnion(selection.initiallyDeselected(in: plan))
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
            // Saved at most once a second and at the end: rewriting the whole record after every move
            // costs up to the record's size per move. A crash loses at most the last second of records;
            // those items are still in the Trash and can be put back from Finder.
            var batchIDs: [AgentID: UUID] = [:]
            var unsaved = false
            var lastSave = ContinuousClock.now
            while case .result(_, let unitID, let outcome) = await session.next() {
                cleanup?.outcomes[unitID] = outcome
                if outcome == .moved {
                    recordTrashed(await session.trashed, batchIDs: &batchIDs)
                    unsaved = true
                }
                if unsaved, ContinuousClock.now - lastSave >= .seconds(1) {
                    saveRestoreBatches()
                    unsaved = false
                    lastSave = .now
                }
                if cleanup?.stopRequested == true { await session.cancel() }
            }
            if unsaved { saveRestoreBatches() }
            if let outcomes = cleanup?.outcomes { recordHistory(state.selectedGroups, outcomes: outcomes) }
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
    }

    private func recordHistory(_ groups: [CleanupGroup], outcomes: [CleanupUnit.ID: CleanupOutcome]) {
        let now = Date()
        let entries = AgentID.allCases.compactMap {
            CleanupHistoryEntry(agent: $0, groups: groups, outcomes: outcomes, date: now)
        }
        // The history is a summary; a failed save loses only this summary, never a restore record.
        if let kept = try? historyStore.append(entries) { history = kept } else { history = Array((entries + history).prefix(CleanupHistoryStore.maxEntries)) }
    }

    func clearHistory() {
        guard cleanup == nil else { return }
        history = []
        historyStore.clear()
    }

    // MARK: Restore

    /// Puts one moved group back. Returns a message when nothing, or not everything, was restored.
    func restore(groupID: String, in batchID: UUID) -> String? {
        guard !isScanning, cleanup == nil else { return String(localized: "Wait for the current scan or cleanup to finish.") }
        guard let index = restoreBatches.firstIndex(where: { $0.id == batchID }) else {
            return String(localized: "This item is no longer in the restore record.")
        }
        let batch = restoreBatches[index]
        let items = batch.items.filter { $0.groupID == groupID }
        guard !items.isEmpty else { return String(localized: "This item is no longer in the restore record.") }
        // Identity is read inside access, so a folder added again under a new ID still matches.
        let candidates = grantedRoots.filter { $0.agent == batch.agent }
        let access = ScopedAccess(urls: candidates.map(\.url))
        defer { access.stop() }
        guard let root = candidates.first(where: { root in items.allSatisfy { $0.belongs(to: root) } }) else {
            return String(localized: "The folder these items came from is no longer granted. Put them back from the Trash in Finder.")
        }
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
