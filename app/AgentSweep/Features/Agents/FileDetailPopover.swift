import AgentSweepCore
import AppKit
import SwiftUI

struct FileDetailPopover: View {
    let artifact: Artifact

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Section {
                    DetailField("Name") { Text(artifact.displayName) }
                    DetailField("Safety") {
                        SafetyBadge(safety: artifact.effectiveSafety)
                    }
                    DetailField("Type") { Text(artifact.classification.category.displayName) }
                    DetailField("Agent") { Text(artifact.agent.displayName) }
                    DetailField("Size") { Text(artifact.sizeBytes.formatted(.byteCount(style: .file))) }
                    if let modified = artifact.modifiedAt {
                        DetailField("Modified") { Text(modified.formatted(date: .abbreviated, time: .standard)) }
                    }
                    DetailField("Path") { Text(artifact.relativePath).font(.callout.monospaced()) }
                }
                if let session = artifact.session {
                    Section("Conversation") {
                        if let path = session.projectPath {
                            DetailField("Project") { Text(RealHome.abbreviate(URL(fileURLWithPath: path))) }
                        }
                        DetailField("First Message") { Text(session.displayTitle) }
                        DetailField("Title status") { Text(session.titleStatus.explanation) }
                    }
                }
                Section("Reason") {
                    Text(artifact.classification.reason)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(activityText(artifact))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    DetailField("Rule") { Text(artifact.classification.ruleID).font(.caption.monospaced()) }
                }
                Section("Move unit") {
                    if let provider = AgentProviders.all[artifact.agent] {
                        let components = artifact.relativePath.split(separator: "/").map(String.init)
                        let directory = provider.cleanupDirectory(for: artifact.classification, components: components)
                        Text(directory?.joined(separator: "/") ?? (artifact.classification.isConversation ? "Transcript and dedicated related folders" : "Individual file"))
                            .font(.callout).textSelection(.enabled)
                    }
                }
                Section {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([artifact.url])
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 380, height: 520)
        .background(Palette.card)
    }

    private func activityText(_ artifact: Artifact) -> String {
        switch artifact.activity {
        case .active: "Changed recently, or the agent holds a lock on it. It cannot be moved yet."
        case .notApplicable:
            artifact.classification.quietPeriod == nil
                ? "No activity check applies to this item."
                : "Unchanged for the required quiet period, and no lock is held. This does not prove the agent has quit."
        }
    }
}

/// Label above a wrapping, selectable value, so long names and paths stay readable in a detail popover.
private struct DetailField<Value: View>: View {
    let title: String
    let value: Value

    init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
