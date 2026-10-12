import AgentSweepCore
import AppKit
import SwiftUI

struct ArtifactInspectorView: View {
    let artifact: Artifact?

    var body: some View {
        if let artifact {
            Form {
                Section {
                    InspectorField("Name") { Text(artifact.displayName) }
                    InspectorField("Safety") {
                        SafetyBadge(safety: artifact.effectiveSafety)
                    }
                    InspectorField("Type") { Text(artifact.classification.category.displayName) }
                    InspectorField("Agent") { Text(artifact.agent.displayName) }
                    InspectorField("Size") { Text(artifact.sizeBytes.formatted(.byteCount(style: .file))) }
                    if let modified = artifact.modifiedAt {
                        InspectorField("Modified") { Text(modified.formatted(date: .abbreviated, time: .standard)) }
                    }
                    InspectorField("Path") { Text(artifact.relativePath).font(.callout.monospaced()) }
                }
                if let session = artifact.session {
                    Section("Conversation") {
                        if let path = session.projectPath {
                            InspectorField("Project") { Text(RealHome.abbreviate(URL(fileURLWithPath: path))) }
                        }
                        InspectorField("First Message") { Text(session.title ?? "No messages") }
                    }
                }
                Section("Reason") {
                    Text(artifact.classification.reason)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(activityText(artifact))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    InspectorField("Rule") { Text(artifact.classification.ruleID).font(.caption.monospaced()) }
                }
                Section {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([artifact.url])
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No Selection", systemImage: "sidebar.right")
        }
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

/// Label above a wrapping, selectable value, so long names and paths stay readable in a narrow inspector.
private struct InspectorField<Value: View>: View {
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
