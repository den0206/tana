import SwiftUI

@main
struct TanaApp: App {
    @State private var model: AppModel
    @AppStorage(AppModel.scanOnLaunchKey) private var scanOnLaunch = false

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("--onboarding-probe") {
            OnboardingState.runChecks()
            exit(0)
        }
        if CommandLine.arguments.contains("--sandbox-probe") {
            SandboxProbe.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--sandbox-probe-trash") {
            SandboxProbe.runTrash()
            exit(0)
        }
        if CommandLine.arguments.contains("--scan-probe") {
            SandboxProbe.runScan()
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
                Toggle("Scan at launch", isOn: $scanOnLaunch)
            }
            CommandGroup(replacing: .help) {
                Link("tana Support", destination: websiteURL("support.html"))
                Link("Privacy Policy", destination: websiteURL("privacy.html"))
                Link("Terms of Use", destination: websiteURL("terms.html"))
            }
        }
    }

    private func websiteURL(_ page: String) -> URL {
        let base = URL(string: "https://nademo-site.web.app/tana/")!
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return (language == "ja" ? base : base.appending(path: "en", directoryHint: .isDirectory))
            .appending(path: page)
    }
}
