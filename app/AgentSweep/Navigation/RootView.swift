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
            // The title bar is hidden, so content starts at the window's top edge.
            .ignoresSafeArea(.container, edges: .top)
        }
        .font(.system(size: 14))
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Palette.lime).frame(width: 10, height: 18)
                    .accessibilityHidden(true)
                Text("Agent Sweep").font(.system(size: 15, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 22)
            link("Overview", .overview)
            ForEach(AgentID.allCases) { agent in
                // Before any folder is granted the agent pages have nothing to show.
                link(agent.displayName, .agent(agent), color: model.grantedRoots.isEmpty ? Palette.disabled : Palette.ink)
            }
            Spacer(minLength: 0)
            link("Recently moved", .recentlyMoved, color: Palette.muted)
        }
        .padding(.horizontal, 14)
        // Clears the window buttons.
        .padding(.top, 44)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.sidebar)
        .ignoresSafeArea(.container, edges: .top)
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(220)
    }

    private func link(_ title: String, _ route: AppRoute, color: Color = Palette.ink) -> some View {
        let selected = (selection ?? .overview) == route
        return Button { selection = route } label: {
            Text(title)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? Palette.ink : color)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Palette.navSelected : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
