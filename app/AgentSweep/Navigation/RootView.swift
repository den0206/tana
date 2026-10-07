import AgentSweepCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView(selection: $model.selectedRoute)
        } detail: {
            switch model.selectedRoute {
            case .agent(let agent):
                AgentDetailView(agent: agent)
            case .overview, nil:
                OverviewView()
            }
        }
        .inspector(isPresented: $model.isInspectorPresented) {
            ArtifactInspectorView(artifact: model.selectedArtifact)
                .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
        }
        .toolbar {
            MainToolbar()
        }
        .sheet(
            isPresented: Binding(get: { model.cleanup != nil }, set: { if !$0 { model.closeCleanup() } })
        ) {
            CleanupReviewView()
        }
        .alert(
            model.folderNotice?.title ?? "",
            isPresented: Binding(get: { model.folderNotice != nil }, set: { if !$0 { model.folderNotice = nil } }),
            presenting: model.folderNotice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .dialogIcon(model.folderNotice.map { Image(systemName: $0.isError ? "xmark.octagon.fill" : "checkmark.circle.fill") })
    }
}

struct SidebarView: View {
    @Binding var selection: AppRoute?

    var body: some View {
        List(selection: $selection) {
            Label("Overview", systemImage: "gauge.with.dots.needle.33percent")
                .tag(AppRoute.overview)
            Section("Agents") {
                ForEach(AgentID.allCases) { agent in
                    Label(agent.displayName, systemImage: "terminal")
                        .tag(AppRoute.agent(agent))
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 200)
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if model.isScanning {
                Button("Cancel Scan", systemImage: "stop.circle") { model.cancelScan() }
            } else {
                Button("Scan", systemImage: "arrow.clockwise") { model.startScan() }
                    .disabled(model.grantedRoots.isEmpty)
            }
        }
    }
}
