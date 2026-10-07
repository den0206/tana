import Foundation

/// Per-root facts a provider reads once before enumeration.
public struct ProviderContext: Sendable {
    public let root: AuthorizedRoot
    public let values: [String: String]

    public init(root: AuthorizedRoot, values: [String: String] = [:]) {
        self.root = root
        self.values = values
    }
}

public protocol AgentProvider: Sendable {
    var id: AgentID { get }

    /// Standard storage candidates. Access is not granted yet, so existence is not checked.
    func defaultRootCandidates(homeDirectory: URL) -> [URL]

    /// Whether a granted root looks like this agent's storage. Must be called inside scoped access.
    func detect(rootURL: URL) -> Bool

    func prepare(root: AuthorizedRoot) -> ProviderContext

    /// Classifies by path only. `components` are relative to the root.
    func classify(components: [String], isSymbolicLink: Bool, context: ProviderContext) -> ArtifactClassification

    func activityStatus(for classification: ArtifactClassification, context: ProviderContext) -> AgentActivityStatus

    /// Root-relative directory that a rule defines as one cleanup unit (design §14), or nil to move
    /// the file alone.
    func cleanupDirectory(for classification: ArtifactClassification) -> [String]?
}

extension AgentProvider {
    public func cleanupDirectory(for classification: ArtifactClassification) -> [String]? { nil }
}

public enum AgentProviders {
    public static let all: [AgentID: any AgentProvider] = [
        .claudeCode: ClaudeCodeProvider(),
        .codex: CodexProvider(),
    ]
}

enum PathRules {
    static func isUUID(_ value: some StringProtocol) -> Bool {
        value.count == 36 && UUID(uuidString: String(value)) != nil
    }

    static let symlink = ArtifactClassification(
        category: .symbolicLink, safety: .protected, ruleID: "common.symlink.v2",
        reason: "Symbolic links are never followed or cleaned.")
}
