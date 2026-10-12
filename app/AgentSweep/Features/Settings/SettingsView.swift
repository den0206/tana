import AgentSweepCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            ForEach(AgentID.allCases) { agent in
                Section(agent.displayName) {
                    ForEach(model.roots(for: agent)) { root in
                        RootStatusLine(root: root, alwaysShowsRemove: true)
                    }
                    Button("Add Folder…") { model.addFolder(for: agent) }
                }
            }
            Section {
                Button("Clear Restore Records") { model.clearRestoreRecords() }
                    .disabled(model.restoreBatches.isEmpty)
            } header: {
                Text("Restore")
            } footer: {
                Text(
                    "Agent Sweep remembers where the last 20 cleanups moved items, for 30 days, so they can be put back. Only paths are stored. Clearing the records leaves the items in the Trash."
                )
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 460)
    }
}
