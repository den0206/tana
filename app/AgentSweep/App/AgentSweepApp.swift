import SwiftUI

@main
struct AgentSweepApp: App {
    @State private var model: AppModel

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("--sandbox-probe") {
            SandboxProbe.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--sandbox-probe-trash") {
            SandboxProbe.runTrash()
            exit(0)
        }
        #endif
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .frame(minWidth: 1120, minHeight: 680)
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)

        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Folder Settings…") { model.showFolders() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
