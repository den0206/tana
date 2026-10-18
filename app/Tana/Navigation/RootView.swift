import TanaCore
import SwiftUI

struct RootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.onboarding.step != nil {
                OnboardingView()
            } else {
                mainView
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Palette.ink)
        .tint(Palette.check)
        .preferredColorScheme(.light)
    }

    private var mainView: some View {
        @Bindable var model = model
        return NavigationSplitView {
            SidebarView(selection: $model.selectedRoute)
        } detail: {
            Group {
                switch model.selectedRoute {
                case .agent(let agent): AgentDetailView(agent: agent)
                case .heatMap: HeatMapView()
                case .recentlyMoved: RecentlyMovedView()
                case .history: CleanupHistoryView()
                case .overview, nil: OverviewView()
                }
            }
            .id(model.selectedRoute ?? .overview)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.selectedRoute)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
            // The title bar is hidden, so content starts at the window's top edge.
            .ignoresSafeArea(.container, edges: .top)
        }
        .sheet(isPresented: Binding(get: { model.cleanup != nil }, set: { if !$0 { model.closeCleanup() } })) {
            CleanupReviewView()
        }
        .sheet(isPresented: Binding(get: { model.folderNotice != nil }, set: { if !$0 { model.folderNotice = nil } })) {
            if let notice = model.folderNotice { FolderNoticeSheet(notice: notice) { model.folderNotice = nil } }
        }
    }
}

/// Result of adding or removing a folder: a green check for success, a red mark for failure.
private struct FolderNoticeSheet: View {
    let notice: FolderNotice
    let close: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark" : "checkmark")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(notice.isError ? Palette.danger : Palette.okInk)
                .frame(width: 48, height: 48)
                .background(notice.isError ? Palette.dangerFill : Palette.okFill, in: .circle)
                .accessibilityLabel(notice.isError ? String(localized: "Failed") : String(localized: "Done"))
                .padding(.bottom, 4)
            Text(notice.title).font(.system(size: 17, weight: .bold)).multilineTextAlignment(.center)
            Text(notice.message).font(.system(size: 13)).foregroundStyle(Palette.body).lineSpacing(3)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(action: close) { Text("OK").frame(maxWidth: .infinity) }
                .buttonStyle(SweepButtonStyle(prominent: true, height: 36, radius: 8, weight: .bold))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 10)
        }
        .padding(24)
        .frame(width: 340)
        .background(Palette.card)
        .foregroundStyle(Palette.ink)
    }
}

private struct SidebarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Binding var selection: AppRoute?
    @Namespace private var selectionHighlight

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("tana").font(.system(size: 24, weight: .semibold, design: .rounded)).tracking(-0.8)
                    Text(verbatim: "Agent Cleaner")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(verbatim: "v\(version)")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.muted)
                            .fixedSize()
                            .accessibilityLabel(Text("Version \(version)"))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 22)
            link(String(localized: "Overview"), .overview, symbol: "square.grid.2x2")
            Text("Agents")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted)
                .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(AgentID.allCases) { agent in
                // Before any folder is granted the agent pages have nothing to show.
                link(agent.displayName, .agent(agent), color: model.grantedRoots.isEmpty ? Palette.disabled : Palette.ink)
            }
            Text("Insights")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted)
                .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            link("HeatMap", .heatMap, symbol: "chart.bar.xaxis")
            Spacer(minLength: 0)
            link(String(localized: "Recently moved"), .recentlyMoved, color: Palette.muted)
            link(String(localized: "Cleanup History"), .history, color: Palette.muted)
            Button(action: model.showOnboarding) {
                Label("Show Introduction", systemImage: "questionmark.circle")
                    .foregroundStyle(Palette.muted)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(model.isScanning || model.cleanup != nil)
        }
        .padding(.horizontal, 14)
        // Clears the window buttons.
        .padding(.top, 44)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.sidebar)
        .ignoresSafeArea(.container, edges: .top)
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(250)
    }

    private func link(_ title: String, _ route: AppRoute, color: Color = Palette.ink, symbol: String? = nil) -> some View {
        let selected = (selection ?? .overview) == route
        return Button { selection = route } label: {
            HStack(spacing: 10) {
                if case .agent(let agent) = route {
                    AgentBadge(agent: agent).accessibilityHidden(true)
                } else if let symbol {
                    Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
                }
                Text(title)
            }
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? Palette.ink : color)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8).fill(Palette.navSelected)
                            .matchedGeometryEffect(
                                id: [.recentlyMoved, .history].contains(route) ? "footerSelection" : "sidebarSelection", in: selectionHighlight)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
