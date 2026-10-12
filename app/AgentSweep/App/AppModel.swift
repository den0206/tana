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

    let agent: AgentID
    /// Matching files counted in totals but not retained for this plan.
    let unlistedItemCount: Int
    let mode: CleanupMode
    var historyConfirmed = false
    var phase: Phase = .preparing
    var plan: CleanupPlan?
    var deselected: Set<CleanupUnit.ID> = []
    var outcomes: [CleanupUnit.ID: CleanupOutcome] = [:]

    var selectedUnits: [CleanupUnit] {
        plan?.units.filter { !deselected.contains($0.id) } ?? []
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
    var selectedArtifactID: Artifact.ID? {
        didSet { if selectedArtifactID != nil { isInspectorPresented = true } }
    }
    var isInspectorPresented = false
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

    private let bookmarks = BookmarkStore()
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private var cleanupTask: Task<Void, Never>?
    private var cleanupSession: CleanupSession?

    init() {
        reloadRoots()
    }

    var selectedArtifact: Artifact? {
        guard let selectedArtifactID else { return nil }
        return results.retainedItems.first { $0.id == selectedArtifactID }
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

    /// Every resolvable root, including unrecognized ones, so new folders cannot overlap any of them.
    private var resolvedRootURLs: [URL] {
        roots.compactMap(\.url)
    }

    func roots(for agent: AgentID) -> [RootEntry] {
        roots.filter { $0.agent == agent }
    }

    // MARK: Folder access

    func addFolder(for agent: AgentID) {
        let candidate = AgentFolders.standard(for: agent)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.prompt = "Grant Access"
        if let candidate {
            panel.message =
                "Select the “\(candidate.lastPathComponent)” folder in your home folder, then click Grant Access. Only this folder will be scanned."
            // Open at the parent so the folder itself is visible and selectable.
            panel.directoryURL = candidate.deletingLastPathComponent()
        } else {
            panel.message = "Select the \(agent.displayName) data folder. Only this folder will be scanned."
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try bookmarks.add(url: url, agent: agent, existing: resolvedRootURLs)
        } catch {
            folderNotice = FolderNotice(isError: true, title: "Folder Not Added", message: error.message)
            return
        }
        folderNotice = FolderNotice(
            isError: false, title: "\(agent.displayName) Folder Added",
            message: "Access to \(RealHome.abbreviate(url)) was granted. Run a scan to see its storage.")
        invalidateResults()
        reloadRoots()
    }

    func removeRoot(_ id: UUID) {
        do {
            try bookmarks.remove(id: id)
        } catch {
            folderNotice = FolderNotice(isError: true, title: "Folder Not Removed", message: error.message)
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
        results.removeAll(agents: scope)
        if let selected = selectedArtifact, scope.contains(selected.agent) { selectedArtifactID = nil }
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
                scanTask = nil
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

    /// Opens a bounded review. History starts deselected and requires acknowledgement before execution.
    func reviewCleanup(for agent: AgentID, mode: CleanupMode = .safeItems) {
        guard !isScanning, cleanup == nil else { return }
        let roots = grantedRoots.filter { $0.agent == agent }
        let artifacts = results.retainedItems.filter { $0.agent == agent && mode.accepts($0) }
        let total = mode == .safeItems
            ? results.total(agent: agent, safety: .safe).count
            : results.total(agent: agent, safeties: [.review, .unknown], category: .session).count
        let unlisted = max(0, total - artifacts.count)
        let scanID = scanGeneration
        cleanup = CleanupState(agent: agent, unlistedItemCount: unlisted, mode: mode)
        let requestID = cleanup?.id

        cleanupTask = Task {
            let access = ScopedAccess(urls: roots.map(\.url))
            defer { access.stop() }
            let accessible = roots.filter { access.isAccessing($0.url) }
            let plan = await Task.detached {
                CleanupPlanner.plan(
                    artifacts: artifacts, roots: accessible, providers: AgentProviders.all, scanID: scanID, mode: mode)
            }.value
            guard !Task.isCancelled, cleanup?.id == requestID, cleanup?.phase == .preparing else { return }
            cleanupTask = nil
            cleanup?.plan = plan
            if mode == .conversationHistory { cleanup?.deselected = Set(plan.units.map(\.id)) }
            cleanup?.phase = .reviewing
        }
    }

    func runCleanup() {
        guard let state = cleanup, state.phase == .reviewing, let plan = state.plan else { return }
        guard plan.scanID == scanGeneration else {
            cleanup = nil
            return
        }
        guard state.mode != .conversationHistory || state.historyConfirmed else { return }
        let units = state.selectedUnits
        guard !units.isEmpty else { return }
        let roots = grantedRoots.filter { $0.agent == state.agent }
        cleanup?.phase = .running

        cleanupTask = Task {
            // Scoped access must outlive every move, so it is released only after `.finished`.
            let access = ScopedAccess(urls: roots.map(\.url))
            let session = CleanupSession(
                plan: plan, units: units, roots: roots.filter { access.isAccessing($0.url) },
                providers: AgentProviders.all, historyConfirmed: state.historyConfirmed)
            cleanupSession = session
            defer {
                access.stop()
                cleanupTask = nil
                cleanupSession = nil
            }
            while case .result(let unitID, let outcome) = await session.next() {
                cleanup?.outcomes[unitID] = outcome
            }
            cleanup?.phase = .finished
        }
    }

    /// Stops after the current move. Finished moves stay in the Trash (design §20).
    func stopCleanup() {
        guard let session = cleanupSession else { return }
        Task { await session.cancel() }
    }

    /// Closes the review. After a run the agent is rescanned, because the old results no longer match.
    func closeCleanup() {
        guard let state = cleanup, state.phase != .running else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        cleanup = nil
        if state.phase == .finished { startScan(agents: [state.agent]) }
    }

    /// Root changes invalidate results and selection (design §23). A running scan is cancelled
    /// and its remaining batches are discarded by the generation check.
    private func invalidateResults() {
        if cleanup?.phase != .running {
            cleanupTask?.cancel()
            cleanup = nil
        }
        scanTask?.cancel()
        scanGeneration += 1
        results = ScanResultStore()
        lastCompletion = [:]
        selectedArtifactID = nil
        scanState = .idle
    }
}
