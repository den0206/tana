import SwiftUI

@main
struct AgentSweepApp: App {
    @State private var model: AppModel

    init() {
        if CommandLine.arguments.contains("--sandbox-probe") {
            SandboxProbe.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--sandbox-probe-trash") {
            SandboxProbe.runTrash()
            exit(0)
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1240, height: 780)

        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Folder Settings…") { model.showFolders() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
