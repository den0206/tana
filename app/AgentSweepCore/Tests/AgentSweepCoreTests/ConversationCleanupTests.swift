import Darwin
import Foundation
import Testing

@testable import AgentSweepCore

private let conversationID = "11111111-1111-4111-8111-111111111111"

private final class ConversationFixture {
    let base: URL
    let root: AuthorizedRoot
    let transcriptPath: String
    var transcript: URL { root.url.appending(path: transcriptPath) }
    var trash: CleanupSession.Trash {
        let destination = base.appending(path: "Trash/transcript.jsonl")
        return { try FileManager.default.moveItem(at: $0, to: destination) }
    }

    init(_ agent: AgentID) throws {
        base = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-conversation-\(UUID())")
        root = AuthorizedRoot(id: UUID(), agent: agent, url: base.appending(path: "home"))
        transcriptPath = agent == .codex
            ? "sessions/2026/10/12/rollout-2026-10-12T10-00-00-\(conversationID).jsonl"
            : "projects/project/\(conversationID).jsonl"
        try FileManager.default.createDirectory(at: base.appending(path: "Trash"), withIntermediateDirectories: true)
        try write(transcriptPath)
        for path in ["history.jsonl", "config.toml", "settings.json", "auth.json", "state_5.sqlite",
                     "projects/project/memory/MEMORY.md", "projects/project/\(conversationID)/subagents/agent-a.jsonl",
                     "file-history/\(conversationID)/checkpoint", "generated_images/\(conversationID)/image.png"] {
            try write(path)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func write(_ path: String) throws {
        let url = root.url.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Synthetic transcript, never real user data.\n".utf8).write(to: url)
    }

    func plan(_ mode: CleanupMode = .conversationHistory) async -> CleanupPlan {
        let scan = ScanSession(roots: [root], providers: AgentProviders.all)
        var store = ScanResultStore()
        while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
        return CleanupPlanner.plan(
            artifacts: store.retainedItems, roots: [root], providers: AgentProviders.all, scanID: 1, mode: mode)
    }

    func session(_ plan: CleanupPlan, confirmed: Bool = true) -> CleanupSession {
        CleanupSession(plan: plan, roots: [root], providers: AgentProviders.all, trash: trash,
                       historyConfirmed: confirmed)
    }
}

@Suite struct ConversationCleanupTests {
    @Test(arguments: [AgentID.claudeCode, .codex])
    func requiresConfirmationAndMovesOnlyTranscript(agent: AgentID) async throws {
        let fixture = try ConversationFixture(agent)
        let safePlan = await fixture.plan(.safeItems)
        #expect(safePlan.units.isEmpty)
        let plan = await fixture.plan()
        #expect(plan.mode == .conversationHistory)
        #expect(plan.units.map(\.relativePath) == [fixture.transcriptPath])
        let unit = try #require(plan.units.first)
        let refused = fixture.session(plan, confirmed: false)
        #expect(await refused.next() == .result(unitID: unit.id, outcome: .skipped(.confirmationRequired)))
        #expect(FileManager.default.fileExists(atPath: fixture.transcript.path))
        let accepted = fixture.session(plan)
        #expect(await accepted.next() == .result(unitID: unit.id, outcome: .moved))
        #expect(!FileManager.default.fileExists(atPath: fixture.transcript.path))
        for path in ["history.jsonl", "auth.json", "state_5.sqlite",
                     "projects/project/memory/MEMORY.md", "projects/project/\(conversationID)/subagents/agent-a.jsonl"] {
            #expect(FileManager.default.fileExists(atPath: fixture.root.url.appending(path: path).path))
        }
        // Simulate Finder restoration; a new scan can recognize the transcript again.
        try FileManager.default.moveItem(at: fixture.base.appending(path: "Trash/transcript.jsonl"), to: fixture.transcript)
        #expect(await fixture.plan().units.count == 1)
    }

    @Test func changedTranscriptIsSkipped() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        let plan = await fixture.plan()
        let unit = try #require(plan.units.first)
        try Data("Changed after review".utf8).write(to: fixture.transcript)
        #expect(await fixture.session(plan).next() == .result(unitID: unit.id, outcome: .skipped(.itemChanged)))
    }

    @Test func codexLockIsCheckedDuringPlanningAndBeforeMove() async throws {
        let fixture = try ConversationFixture(.codex)
        let plan = await fixture.plan()
        let unit = try #require(plan.units.first)
        try fixture.write("thread-writer-locks/\(conversationID).lock")
        let fd = open(fixture.root.url.appending(path: "thread-writer-locks/\(conversationID).lock").path, O_RDWR)
        #expect(fd >= 0)
        defer { close(fd) }
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(await fixture.plan().units.isEmpty)
        #expect(await fixture.session(plan).next() == .result(unitID: unit.id, outcome: .skipped(.inUse)))
    }

    @Test func replacedParentSymlinkIsSkipped() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        let plan = await fixture.plan()
        let unit = try #require(plan.units.first)
        let parent = fixture.transcript.deletingLastPathComponent()
        let moved = fixture.base.appending(path: "moved-project")
        try FileManager.default.moveItem(at: parent, to: moved)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: moved)
        #expect(await fixture.session(plan).next() == .result(unitID: unit.id, outcome: .skipped(.pathChanged)))
    }

    @Test func hardLinkedTranscriptIsExcluded() async throws {
        let fixture = try ConversationFixture(.claudeCode)
        try FileManager.default.linkItem(at: fixture.transcript, to: fixture.base.appending(path: "shared.jsonl"))
        #expect(await fixture.plan().units.isEmpty)
    }

    @Test func transcriptURLMustMatchAuthorizedRelativePath() throws {
        let fixture = try ConversationFixture(.claudeCode)
        let outside = fixture.base.appending(path: "outside.jsonl")
        try Data("Synthetic outside file".utf8).write(to: outside)
        let provider = ClaudeCodeProvider()
        let classification = provider.classify(
            components: fixture.transcriptPath.split(separator: "/").map(String.init), isSymbolicLink: false,
            context: ProviderContext(root: fixture.root))
        let artifact = Artifact(
            agent: .claudeCode, rootID: fixture.root.id, url: outside, relativePath: fixture.transcriptPath,
            classification: classification, activity: .unverified, sizeBytes: 22, modifiedAt: nil,
            fingerprint: ArtifactFingerprint.read(path: outside.path))
        let plan = CleanupPlanner.plan(
            artifacts: [artifact], roots: [fixture.root], providers: AgentProviders.all, scanID: 1,
            mode: .conversationHistory)
        #expect(plan.units.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func unrecognizedRolloutLocationsAreExcluded() async throws {
        let fixture = try ConversationFixture(.codex)
        try fixture.write("sessions/unrecognized/rollout-\(conversationID).jsonl")
        try fixture.write("sessions/2026/10/12/unknown/rollout-\(conversationID).jsonl")
        try fixture.write("archived_sessions/rollout-2026-10-12T10-00-00-22222222-2222-4222-8222-222222222222.jsonl")
        #expect(await fixture.plan().units.count == 2)
    }
}
