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
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 360)
    }
}
