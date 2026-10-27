import Foundation

public struct ScanTotalKey: Hashable, Sendable {
    public let agent: AgentID
    public let category: ArtifactCategory
    public let safety: SafetyLevel
}

public struct ScanTotal: Sendable, Equatable {
    public init() {}
    public var count = 0
    public var bytes: Int64 = 0
}

/// Everything scanned for one conversation: its transcript and the files dedicated to it.
public struct SessionSummary: Identifiable, Sendable {
    public var id: String { "\(rootID.uuidString)/\(sessionID)" }
    public let rootID: UUID
    public let agent: AgentID
    public let sessionID: String
    /// The transcript. Nil when only related files remain.
    public var transcript: Artifact?
    public var fileCount = 0
    public var bytes: Int64 = 0
    public var modifiedAt: Date?
    public internal(set) var inUse = false
    var relatedSafety: SafetyLevel?
    public var parts: [SessionPartKind: ScanTotal] = [:]

    /// Uses the latest change across the transcript and every dedicated file.
    public func isOlder(thanDays days: Int, now: Date = Date()) -> Bool {
        guard transcript != nil, safety == .review, let modifiedAt else { return false }
        return modifiedAt < now.addingTimeInterval(-Double(max(1, days)) * 86_400)
    }

    /// In Use if any file is; otherwise the transcript's rule result, or the related files' when it is gone.
    public var safety: SafetyLevel {
        inUse ? .inUse : transcript?.classification.safety ?? relatedSafety ?? .unknown
    }

    /// Every word of `query` appears in the title or the project's location. Only metadata already
    /// held in memory is searched; transcripts are never read for this (design §12, §41).
    public func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let info = transcript?.session
        let fields = [info?.title, info?.projectPath, info?.projectID].compactMap(\.self)
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }
}

private struct ItemGroupKey: Hashable, Sendable {
    let agent: AgentID
    let safety: SafetyLevel
}

/// Aggregates every scanned artifact but retains only the largest `maxItemsPerGroup` per agent and
/// safety level (design §3.2), so small Safe items are not crowded out by large sessions.
/// Totals are keyed by enum values, so their size is bounded regardless of input size.
public struct ScanResultStore: Sendable {
    public private(set) var totals: [ScanTotalKey: ScanTotal] = [:]
    public private(set) var heatMap = HeatMapData()
    private var groups: [ItemGroupKey: [Artifact]] = [:]
    private var sessions: [String: SessionSummary] = [:]
    /// The part of `totals` that belongs to files counted in `sessions`.
    private var sessionFileTotals: [ScanTotalKey: ScanTotal] = [:]
    /// Real path of each project, learned from any transcript that records it.
    private var projectPaths: [String: String] = [:]
    /// Conversations kept in `sessions` for each agent, bounded by `ResourceLimits.maxSessions`.
    private var sessionCounts: [AgentID: Int] = [:]
    /// Conversations left out of `sessions` after their agent reached `ResourceLimits.maxSessions`.
    private var omittedSessions: [AgentID: Int] = [:]
    private let maxItemsPerGroup: Int

    public init(maxItemsPerGroup: Int = ResourceLimits.standard.maxResultItemsPerGroup) {
        self.maxItemsPerGroup = maxItemsPerGroup
    }

    public var aggregatedCount: Int { totals.values.reduce(0) { $0 + $1.count } }

    public var retainedItems: [Artifact] { groups.values.flatMap { $0 } }

    public var omittedItemCount: Int { aggregatedCount - groups.values.reduce(0) { $0 + $1.count } }

    public func items(agent: AgentID, safety: SafetyLevel) -> [Artifact] {
        groups[ItemGroupKey(agent: agent, safety: safety)] ?? []
    }

    public mutating func add(_ artifacts: [Artifact]) {
        guard !artifacts.isEmpty else { return }
        var touched: Set<ItemGroupKey> = []
        for artifact in artifacts {
            heatMap.add(artifact)
            let key = ScanTotalKey(
                agent: artifact.agent, category: artifact.classification.category, safety: artifact.effectiveSafety)
            totals[key, default: ScanTotal()].count += 1
            totals[key, default: ScanTotal()].bytes += artifact.sizeBytes

            if addToSession(artifact) {
                sessionFileTotals[key, default: ScanTotal()].count += 1
                sessionFileTotals[key, default: ScanTotal()].bytes += artifact.sizeBytes
            }

            let group = ItemGroupKey(agent: artifact.agent, safety: artifact.effectiveSafety)
            groups[group, default: []].append(artifact)
            touched.insert(group)
        }
        let retainedLimit = maxItemsPerGroup
        for group in touched {
            groups[group]?.sort { $0.sizeBytes > $1.sizeBytes }
            if let count = groups[group]?.count, count > maxItemsPerGroup {
                groups[group]?.removeSubrange(retainedLimit...)
            }
        }
    }

    /// Whether the file belongs to one conversation: its transcript, or a file dedicated to it.
    public static func isSessionFile(_ artifact: Artifact) -> Bool {
        [.session, .sessionRelated].contains(artifact.classification.category)
            && artifact.classification.groupKey.map(PathRules.isUUID) == true
    }

    /// Returns whether the file was counted in a conversation.
    private mutating func addToSession(_ artifact: Artifact) -> Bool {
        let classification = artifact.classification
        guard Self.isSessionFile(artifact), let id = classification.groupKey else { return false }
        let key = "\(artifact.rootID.uuidString)/\(id)"
        if sessions[key] == nil {
            guard sessionCounts[artifact.agent, default: 0] < ResourceLimits.maxSessions else {
                if classification.isConversation { omittedSessions[artifact.agent, default: 0] += 1 }
                return false
            }
            sessionCounts[artifact.agent, default: 0] += 1
            sessions[key] = SessionSummary(rootID: artifact.rootID, agent: artifact.agent, sessionID: id)
        }
        let kind = AgentProviders.all[artifact.agent]?.sessionPart(components: artifact.relativePath.split(separator: "/").map(String.init)) ?? .other
        sessions[key]?.parts[kind, default: ScanTotal()].count += 1
        sessions[key]?.parts[kind, default: ScanTotal()].bytes += artifact.sizeBytes
        sessions[key]?.fileCount += 1
        sessions[key]?.bytes += artifact.sizeBytes
        if artifact.activity == .active { sessions[key]?.inUse = true }
        if let modified = artifact.modifiedAt, modified > sessions[key]?.modifiedAt ?? .distantPast {
            sessions[key]?.modifiedAt = modified
        }
        if classification.isConversation {
            sessions[key]?.transcript = artifact
            if let info = artifact.session, let path = info.projectPath {
                projectPaths["\(artifact.agent.rawValue)/\(info.projectID)"] = path
            }
        } else {
            sessions[key]?.relatedSafety = classification.safety
        }
        return true
    }

    public func omittedSessionCount(agent: AgentID) -> Int { omittedSessions[agent] ?? 0 }

    /// All agents together, for the Overview.
    public var omittedSessionCount: Int { omittedSessions.values.reduce(0, +) }

    public func sessions(agent: AgentID) -> [SessionSummary] {
        sessions.values.filter { $0.agent == agent }
    }

    /// The project's real path if any of its transcripts records one.
    public func projectPath(agent: AgentID, projectID: String) -> String? {
        projectPaths["\(agent.rawValue)/\(projectID)"]
    }

    /// Drops one agent's results before that agent is scanned again.
    public mutating func removeAll(agents: Set<AgentID>) {
        heatMap.removeAll(agents: agents)
        totals = totals.filter { !agents.contains($0.key.agent) }
        groups = groups.filter { !agents.contains($0.key.agent) }
        sessions = sessions.filter { !agents.contains($0.value.agent) }
        sessionFileTotals = sessionFileTotals.filter { !agents.contains($0.key.agent) }
        projectPaths = projectPaths.filter { key, _ in !agents.contains { key.hasPrefix($0.rawValue + "/") } }
        sessionCounts = sessionCounts.filter { !agents.contains($0.key) }
        omittedSessions = omittedSessions.filter { !agents.contains($0.key) }
        if totals.isEmpty { heatMap = HeatMapData() }
    }

    public func total(
        agent: AgentID? = nil, safety: SafetyLevel? = nil, category: ArtifactCategory? = nil
    ) -> ScanTotal {
        total(agent: agent, safeties: safety.map { [$0] }, category: category)
    }

    public func total(
        agent: AgentID? = nil, safeties: Set<SafetyLevel>?, category: ArtifactCategory? = nil
    ) -> ScanTotal {
        Self.sum(totals, agent: agent, safeties: safeties, category: category)
    }

    /// Totals as the agent page groups them: a conversation counts as a whole under its overall
    /// safety, so one recently changed file puts all of its files under In Use. With a `category`,
    /// only files outside conversations are counted.
    public func groupedTotal(
        agent: AgentID? = nil, safeties: Set<SafetyLevel>, category: ArtifactCategory? = nil
    ) -> ScanTotal {
        var result = Self.sum(totals, agent: agent, safeties: safeties, category: category)
        let inSessions = Self.sum(sessionFileTotals, agent: agent, safeties: safeties, category: category)
        result.count -= inSessions.count
        result.bytes -= inSessions.bytes
        guard category == nil else { return result }
        for session in sessions.values where (agent == nil || session.agent == agent) && safeties.contains(session.safety) {
            result.count += session.fileCount
            result.bytes += session.bytes
        }
        return result
    }

    public func session(for artifact: Artifact) -> SessionSummary? {
        guard Self.isSessionFile(artifact), let id = artifact.classification.groupKey else { return nil }
        return sessions["\(artifact.rootID.uuidString)/\(id)"]
    }

    /// File tabs exclude intact conversations (including active ones); orphans stay in the trees.
    public func fileTreeTotal(agent: AgentID, safeties: Set<SafetyLevel>, category: ArtifactCategory? = nil) -> ScanTotal {
        var result = Self.sum(totals, agent: agent, safeties: safeties, category: category)
        let inSessions = Self.sum(sessionFileTotals, agent: agent, safeties: safeties, category: category)
        result.count -= inSessions.count
        result.bytes -= inSessions.bytes
        if category == nil || category == .sessionRelated {
            for session in sessions.values where session.agent == agent && session.transcript == nil && safeties.contains(session.safety) {
                result.count += session.fileCount
                result.bytes += session.bytes
            }
        }
        return result
    }

    private static func sum(
        _ totals: [ScanTotalKey: ScanTotal], agent: AgentID?, safeties: Set<SafetyLevel>?, category: ArtifactCategory?
    ) -> ScanTotal {
        totals.reduce(into: ScanTotal()) { result, entry in
            guard agent == nil || entry.key.agent == agent, safeties?.contains(entry.key.safety) ?? true,
                category == nil || entry.key.category == category
            else { return }
            result.count += entry.value.count
            result.bytes += entry.value.bytes
        }
    }
}
