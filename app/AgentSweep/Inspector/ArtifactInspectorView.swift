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
                        SafetyBadge(safety: artifact.effectiveSafety, awaitingActivityCheck: artifact.isAwaitingActivityCheck)
                    }
                    InspectorField("Type") { Text(artifact.classification.category.displayName) }
                    InspectorField("Agent") { Text(artifact.agent.displayName) }
                    InspectorField("Size") { Text(artifact.sizeBytes.formatted(.byteCount(style: .file))) }
                    if let modified = artifact.modifiedAt {
                        InspectorField("Modified") { Text(modified.formatted(date: .abbreviated, time: .standard)) }
                    }
                    InspectorField("Path") { Text(artifact.relativePath).font(.callout.monospaced()) }
                }
                Section("Reason") {
                    Text(artifact.classification.reason)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(activityText(artifact.activity))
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

    private func activityText(_ activity: AgentActivityStatus) -> String {
        switch activity {
        case .active: "The agent is writing to this item."
        case .unverified: "Whether the agent is still using this item cannot be verified."
        case .notApplicable: "No activity check applies to this item."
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
