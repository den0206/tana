import AgentSweepCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView(selection: $model.selectedRoute)
        } detail: {
            Group {
                switch model.selectedRoute {
                case .agent(let agent): AgentDetailView(agent: agent).id(agent)
                case .recentlyMoved: RecentlyMovedView()
                case .overview, nil: OverviewView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.check)
        .preferredColorScheme(.light)
        .sheet(isPresented: Binding(get: { model.cleanup != nil }, set: { if !$0 { model.closeCleanup() } })) {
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
    }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: AppRoute?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Palette.lime).frame(width: 10, height: 18)
                    .accessibilityHidden(true)
                Text("Agent Sweep").font(.headline)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            List(selection: $selection) {
                Label("Overview", systemImage: "gauge.with.dots.needle.33percent").tag(AppRoute.overview)
                Section("Agents") {
                    ForEach(AgentID.allCases) { agent in
                        HStack {
                            Text(agent.displayName)
                            Spacer()
                            if model.lastCompletion[agent] != nil {
                                Text(model.results.total(agent: agent).bytes.formatted(.byteCount(style: .file)))
                                    .font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        .tag(AppRoute.agent(agent))
                    }
                }
                Label("Recently moved · \(model.restoreBatches.count)", systemImage: "arrow.uturn.backward")
                    .tag(AppRoute.recentlyMoved)
            }
            .scrollContentBackground(.hidden)
        }
        .background(Palette.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
    }
}
