import Darwin
import Foundation
import Testing

@testable import TanaCore

private let conversationID = "11111111-1111-4111-8111-111111111111"
private let day: TimeInterval = 86_400

/// One synthetic conversation with its related files, shared files, and a stand-in Trash.
private final class ConversationFixture: @unchecked Sendable {
    let base: URL
    let root: AuthorizedRoot
    let transcriptPath: String
    let relatedPaths: [String]
    var transcript: URL { root.url.appending(path: transcriptPath) }
    var trash: CleanupSession.Trash {
        let folder = base.appending(path: "Trash")
        return {
            let destination = folder.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: $0, to: destination)
            return destination
        }
    }

    init(_ agent: AgentID) throws {
        base = FileManager.default.temporaryDirectory.appending(path: "tana-conversation-\(UUID())")
        root = AuthorizedRoot(id: UUID(), agent: agent, url: base.appending(path: "home"))
        switch agent {
        case .codex:
            transcriptPath = "sessions/2026/10/12/rollout-2026-10-12T10-00-00-\(conversationID).jsonl"
            relatedPaths = ["generated_images/\(conversationID)/image.png"]
        case .cursor:
            transcriptPath = "projects/project/agent-transcripts/\(conversationID)/\(conversationID).jsonl"
            relatedPaths = []
        case .claudeCode:
            transcriptPath = "projects/project/\(conversationID).jsonl"
            relatedPaths = ["projects/project/\(conversationID)/subagents/agent-a.jsonl",
                "projects/project/\(conversationID)/note.txt", "file-history/\(conversationID)/checkpoint"]
        }
        try FileManager.default.createDirectory(at: base.appending(path: "Trash"), withIntermediateDirectories: true)
        for path in [transcriptPath] + relatedPaths + [
            "history.jsonl", "config.toml", "settings.json", "auth.json", "state_5.sqlite",
            "projects/project/memory/MEMORY.md", "ide_state.json",
        ] {
            try write(path)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func write(_ path: String, age: TimeInterval = 2 * day) throws {
        let url = root.url.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Synthetic transcript, never real user data.\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.url.appending(path: path).path)
    }

    func scan() async -> [Artifact] {
        let scan = ScanSession(roots: [root], providers: AgentProviders.all)
        var store = ScanResultStore()
        while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
        return store.retainedItems
    }

    func plan() async -> CleanupPlan {
        CleanupPlanner.plan(artifacts: await scan(), roots: [root], providers: AgentProviders.all, scanID: 1)
    }

    func session(_ plan: CleanupPlan) -> CleanupSession {
        CleanupSession(plan: plan, roots: [root], providers: AgentProviders.all, trash: trash)
    }

    func run(_ plan: CleanupPlan) async -> (outcomes: [CleanupOutcome], trashed: [TrashedItem]) {
        let session = session(plan)
        var outcomes: [CleanupOutcome] = []
        while case .result(_, let outcome) = await session.next() { outcomes.append(outcome) }
        return (outcomes, await session.trashed)
    }
}

@Suite struct ConversationCleanupTests {
    @Test(arguments: [AgentID.claudeCode, .codex, .cursor])
    func movesAndRestoresTheConversationAsOneUnit(agent: AgentID) async throws {
        let fixture = try ConversationFixture(agent)
        let plan = await fixture.plan()
        let group = try #require(plan.groups.first)
        #expect(plan.groups.count == 1)
        #expect(group.isConversation)
        #expect(group.units.first?.relativePath == fixture.transcriptPath)
        #expect(group.units.count == [.codex: 2, .cursor: 1, .claudeCode: 3][agent])

        let (outcomes, trashed) = await fixture.run(plan)
        #expect(outcomes == Array(repeating: .moved, count: group.units.count))
        #expect(trashed.count == group.units.count)
        for path in [fixture.transcriptPath] + fixture.relatedPaths { #expect(!fixture.exists(path), "\(path)") }
        for path in ["history.jsonl", "auth.json", "state_5.sqlite", "projects/project/memory/MEMORY.md"] {
            #expect(fixture.exists(path), "\(path)")
        }

        #expect(Restorer.restore(trashed, root: fixture.root) == nil)
        for path in [fixture.transcriptPath] + fixture.relatedPaths { #expect(fixture.exists(path), "\(path)") }
        // Already back in place: a retry changes nothing and reports no failure.
        #expect(Restorer.restore(trashed, root: fixture.root) == nil)
        #expect(await fixture.plan().groups.count == 1)
    }

    @Test func planUsesLatestDedicatedFileChange() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try fixture.write(fixture.transcriptPath, age: 100 * day)
        for path in fixture.relatedPaths { try fixture.write(path, age: 5 * day) }
        let plan = await fixture.plan()
        let group = try #require(plan.groups.first)
        #expect(group.modifiedAt != nil)
        #expect(group.modifiedAt! > Date().addingTimeInterval(-6 * day))
        #expect(group.modifiedAt! < Date().addingTimeInterval(-4 * day))
    }

    @Test func onlyTheTranscriptAndSafeItemsHaveAGroupToSelect() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try fixture.write("file-history/22222222-2222-4222-8222-222222222222/checkpoint", age: 8 * day)
        let artifacts = await fixture.scan()
        let ids = Dictionary(uniqueKeysWithValues: artifacts.map {
            ($0.relativePath, CleanupPlanner.groupID(for: $0, providers: AgentProviders.all))
        })
        let plan = CleanupPlanner.plan(
            artifacts: artifacts, roots: [fixture.root], providers: AgentProviders.all, scanID: 1,
            includeUnverified: true)

        #expect(Set(plan.groups.map(\.id)) == Set(ids.values.compactMap { $0 }))
        #expect(ids["config.toml"] == "\(fixture.root.id.uuidString)/config.toml")
        #expect(ids[fixture.transcriptPath] == "\(fixture.root.id.uuidString)/\(fixture.transcriptPath)")
        #expect(
            ids["file-history/22222222-2222-4222-8222-222222222222/checkpoint"]
                == "\(fixture.root.id.uuidString)/file-history/22222222-2222-4222-8222-222222222222")
        for path in fixture.relatedPaths + ["history.jsonl", "projects/project/memory/MEMORY.md"] {
            #expect(ids[path] == .some(nil), "\(path)")
        }
    }

    @Test func conversationChangedWithinADayIsInUse() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try fixture.write(fixture.transcriptPath, age: 3600)
        #expect(await fixture.plan().groups.isEmpty)
    }

    @Test func recentRelatedFileKeepsTheWholeConversation() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try fixture.write("file-history/\(conversationID)/checkpoint", age: 3600)
        let plan = await fixture.plan()
        #expect(plan.groups.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func unrecognizedFileBesideRelatedFilesKeepsTheWholeConversation() async throws {
        let fixture = try ConversationFixture(.codex)
        try FileManager.default.createSymbolicLink(
            at: fixture.root.url.appending(path: "generated_images/\(conversationID)/link"),
            withDestinationURL: fixture.base)
        #expect(await fixture.plan().groups.isEmpty)
    }

    @Test func changeAfterReviewSkipsEveryUnitOfTheConversation() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        let plan = await fixture.plan()
        try fixture.write("file-history/\(conversationID)/added")
        let (outcomes, trashed) = await fixture.run(plan)
        #expect(outcomes == Array(repeating: .skipped(.itemChanged), count: 3))
        #expect(trashed.isEmpty)
        #expect(fixture.exists(fixture.transcriptPath))
    }

    @Test func skippedUnitSkipsTheRestOfItsConversation() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        let plan = await fixture.plan()
        let trash = fixture.trash
        // The transcript's move changes the second unit after the whole group passed its check.
        let session = CleanupSession(plan: plan, roots: [fixture.root], providers: AgentProviders.all) { url in
            try fixture.write("projects/project/\(conversationID)/added")
            return try trash(url)
        }
        var outcomes: [CleanupOutcome] = []
        while case .result(_, let outcome) = await session.next() { outcomes.append(outcome) }
        #expect(outcomes == [.moved, .skipped(.itemChanged), .skipped(.itemChanged)])
        #expect(fixture.exists("file-history/\(conversationID)/checkpoint"))
    }

    @Test func codexLockIsCheckedDuringPlanningAndBeforeMove() async throws {
        let fixture = try ConversationFixture(.codex)
        let plan = await fixture.plan()
        try fixture.write("thread-writer-locks/\(conversationID).lock")
        let fd = open(fixture.root.url.appending(path: "thread-writer-locks/\(conversationID).lock").path, O_RDWR)
        #expect(fd >= 0)
        defer { close(fd) }
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(await fixture.plan().groups.isEmpty)
        #expect(await fixture.run(plan).outcomes == [.skipped(.inUse), .skipped(.inUse)])
        #expect(fixture.exists(fixture.transcriptPath))
    }

    @Test func replacedParentSymlinkIsSkipped() async throws {
        let fixture = try ConversationFixture(.codex)
        let plan = await fixture.plan()
        let parent = fixture.transcript.deletingLastPathComponent()
        let moved = fixture.base.appending(path: "moved-day")
        try FileManager.default.moveItem(at: parent, to: moved)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: moved)
        #expect(await fixture.run(plan).outcomes == [.skipped(.pathChanged), .skipped(.pathChanged)])
    }

    @Test func hardLinkedTranscriptIsExcluded() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try FileManager.default.linkItem(at: fixture.transcript, to: fixture.base.appending(path: "shared.jsonl"))
        #expect(await fixture.plan().groups.isEmpty)
    }

    @Test func transcriptURLMustMatchAuthorizedRelativePath() throws {
        let fixture = try ConversationFixture(.claudeCode)
        let outside = fixture.base.appending(path: "outside.jsonl")
        try Data("Synthetic outside file".utf8).write(to: outside)
        let classification = ClaudeCodeProvider().classify(
            components: fixture.transcriptPath.split(separator: "/").map(String.init), isSymbolicLink: false,
            context: ProviderContext(root: fixture.root))
        let artifact = Artifact(
            agent: .claudeCode, rootID: fixture.root.id, url: outside, relativePath: fixture.transcriptPath,
            classification: classification, activity: .notApplicable, sizeBytes: 22, modifiedAt: nil,
            fingerprint: ArtifactFingerprint.read(path: outside.path))
        let plan = CleanupPlanner.plan(
            artifacts: [artifact], roots: [fixture.root], providers: AgentProviders.all, scanID: 1)
        #expect(plan.groups.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func unrecognizedRolloutLocationsAreExcluded() async throws {
        let fixture = try ConversationFixture(.codex)
        try fixture.write("sessions/unrecognized/rollout-\(conversationID).jsonl")
        try fixture.write("sessions/2026/10/12/unknown/rollout-\(conversationID).jsonl")
        try fixture.write("archived_sessions/rollout-2026-10-12T10-00-00-22222222-2222-4222-8222-222222222222.jsonl")
        #expect(await fixture.plan().groups.count == 2)
    }

    @Test(arguments: [AgentID.claudeCode, .codex])
    func relatedFilesWithoutATranscriptBecomeSafeAfterAWeek(agent: AgentID) async throws {
        let fixture = try ConversationFixture(agent)
        try FileManager.default.removeItem(at: fixture.transcript)
        #expect(await fixture.plan().groups.isEmpty)

        for path in fixture.relatedPaths { try fixture.write(path, age: 8 * day) }
        let plan = await fixture.plan()
        #expect(plan.groups.count == (agent == .codex ? 1 : 2))
        #expect(plan.groups.allSatisfy { !$0.isConversation && $0.units.allSatisfy(\.isDirectory) })
        #expect(await fixture.run(plan).outcomes.allSatisfy { $0 == .moved })
        for path in fixture.relatedPaths { #expect(!fixture.exists(path), "\(path)") }
    }
}

@Suite struct UnverifiedCleanupTests {
    @Test func unverifiedFilesMoveOnlyWhenPickedAndConfirmed() async throws {
        let fixture = try ConversationFixture(.codex)
        try fixture.write("log/old.log")
        try fixture.write("log/today.log", age: 3600)
        let artifacts = await fixture.scan()
        func plan(_ includeUnverified: Bool) -> CleanupPlan {
            CleanupPlanner.plan(
                artifacts: artifacts.filter { $0.relativePath.hasPrefix("log/") }, roots: [fixture.root],
                providers: AgentProviders.all, scanID: 1, includeUnverified: includeUnverified)
        }
        #expect(artifacts.first { $0.relativePath == "log/today.log" }?.effectiveSafety == .inUse)
        #expect(plan(false).groups.isEmpty)

        let picked = plan(true)
        #expect(picked.units.map(\.relativePath) == ["log/old.log"])
        #expect(picked.groups.first?.isUnverified == true)
        let unit = try #require(picked.units.first)

        let unconfirmed = fixture.session(picked)
        #expect(await unconfirmed.next() == .result(unitID: unit.id, outcome: .skipped(.notConfirmed)))
        #expect(fixture.exists("log/old.log"))

        let confirmed = CleanupSession(
            plan: picked, roots: [fixture.root], providers: AgentProviders.all, trash: fixture.trash,
            allowUnverified: true)
        #expect(await confirmed.next() == .result(unitID: unit.id, outcome: .moved))
        #expect(!fixture.exists("log/old.log"))
        #expect(Restorer.restore(await confirmed.trashed, root: fixture.root) == nil)
        #expect(fixture.exists("log/old.log"))
    }

    @Test func protectedFilesCanNeverBePicked() async throws {
        let fixture = try ConversationFixture(.codex)
        let artifacts = await fixture.scan()
        for path in ["auth.json", "config.toml", "history.jsonl", "state_5.sqlite"] {
            let artifact = try #require(artifacts.first { $0.relativePath == path })
            #expect(CleanupPlanner.groupID(for: artifact, providers: AgentProviders.all) == nil, "\(path)")
        }
        let plan = CleanupPlanner.plan(
            artifacts: artifacts, roots: [fixture.root], providers: AgentProviders.all, scanID: 1,
            includeUnverified: true)
        #expect(!plan.units.contains { ["auth.json", "config.toml", "history.jsonl", "state_5.sqlite"].contains($0.relativePath) })
    }
}

@Suite struct RestoreTests {
    @Test func restoreNeverOverwritesAndMovesNothingOnConflict() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        let trashed = await fixture.run(await fixture.plan()).trashed
        try fixture.write("file-history/\(conversationID)/checkpoint")

        #expect(Restorer.restore(trashed, root: fixture.root) == .occupied("file-history/\(conversationID)"))
        #expect(!fixture.exists(fixture.transcriptPath))
        #expect(trashed.allSatisfy { FileManager.default.fileExists(atPath: $0.trashPath) })
    }

    @Test func restoreRejectsRecordsThatLeaveTheRoot() throws {
        let fixture = try ConversationFixture(.claudeCode)
        let item = TrashedItem(
            groupID: "g", rootID: fixture.root.id, relativePath: "../escape", trashPath: fixture.transcript.path,
            sizeBytes: 1)
        #expect(Restorer.restore([item], root: fixture.root) == .invalidPath)
        #expect(fixture.exists(fixture.transcriptPath))
    }

    @Test func storeKeepsOnlyRecentBatches() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "tana-restore-\(UUID())/restore.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = RestoreStore(fileURL: file)
        #expect(store.load().isEmpty)

        let item = TrashedItem(groupID: "g", rootID: UUID(), relativePath: "a", trashPath: "/t/a", sizeBytes: 1)
        let now = Date()
        var batches = (0..<25).map {
            RestoreBatch(date: now.addingTimeInterval(-Double($0) * 3600), agent: .codex, items: [item])
        }
        batches.append(RestoreBatch(date: now.addingTimeInterval(-31 * day), agent: .codex, items: [item]))
        batches.append(RestoreBatch(date: now, agent: .codex, items: []))
        try store.save(batches)

        let loaded = store.load(now: now)
        #expect(loaded.count == RestoreStore.maxBatches)
        #expect(loaded.first?.date == batches[0].date)
        #expect(loaded.allSatisfy { !$0.items.isEmpty && now.timeIntervalSince($0.date) < RestoreStore.maxAge })
        store.clear()
        #expect(store.load().isEmpty)
    }

    @Test func storeDropsOldestBatchesBeyondItsByteLimit() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "tana-restore-\(UUID())/restore.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = RestoreStore(fileURL: file)
        let now = Date()
        let path = String(repeating: "a", count: 1_000)
        let items = (0..<100).map {
            TrashedItem(groupID: "g\($0)", rootID: UUID(), relativePath: path, trashPath: "/t/\(path)", sizeBytes: 1)
        }
        // About 200KiB each, so 20 batches exceed 1MiB.
        let batches = (0..<20).map {
            RestoreBatch(date: now.addingTimeInterval(-Double($0) * 60), agent: .codex, items: items)
        }
        try store.save(batches)

        let size = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        #expect(size <= RestoreStore.maxBytes)
        let loaded = store.load(now: now)
        #expect(!loaded.isEmpty && loaded.count < batches.count)
        #expect(loaded.first?.date == batches[0].date)
    }
}
