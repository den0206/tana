import TanaCore
import SwiftUI

struct OnboardingState {
    enum Step: Int, CaseIterable {
        case welcome, folders, ready
    }

    private(set) var step: Step?

    init(completed: Bool, hasSavedFolders: Bool) {
        step = completed || hasSavedFolders ? nil : .welcome
    }

    mutating func next(hasAccess: Bool) {
        switch step {
        case .welcome: step = .folders
        case .folders where hasAccess: step = .ready
        default: break
        }
    }

    mutating func back() {
        switch step {
        case .folders: step = .welcome
        case .ready: step = .folders
        default: break
        }
    }

    mutating func finish() { step = nil }

    mutating func restart() { step = .welcome }

    mutating func showFolders() {
        if step != nil { step = .folders }
    }
}

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var notices: [AgentID: FolderNotice] = [:]
    @State private var addsFolder = false
    @AccessibilityFocusState private var headingFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                Image("AppLogo").resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
                Text(verbatim: "tana").font(.system(size: 24, weight: .semibold, design: .rounded)).tracking(-0.8)
                Text(verbatim: "Agent Cleaner").font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
            }
            .frame(maxWidth: 560)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text(stepLabel).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted)
                            Spacer()
                            progress
                        }
                        Text(title)
                            .font(.system(size: 32, weight: .bold)).tracking(-1)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityFocused($headingFocused)
                        content
                    }
                    .padding(30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(Palette.ring).frame(height: 1)
                footer.padding(.horizontal, 30).padding(.vertical, 18)
            }
            .paperCard(radius: 18)
            .frame(maxWidth: 560, maxHeight: 560)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.onboarding.step)
        }
        .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.paper)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: model.onboarding.step) { headingFocused = true }
        .confirmationDialog("Add a folder for which agent?", isPresented: $addsFolder) {
            ForEach(AgentID.allCases) { agent in
                Button(agent.displayName) { chooseFolder(for: agent) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var stepLabel: String {
        switch model.onboarding.step {
        case .welcome: String(localized: "Welcome to tana")
        case .folders: String(localized: "Folder access")
        case .ready: String(localized: "Ready to scan")
        case nil: ""
        }
    }

    private var title: String {
        switch model.onboarding.step {
        case .welcome: String(localized: "A clear view of your agents’ data.")
        case .folders: String(localized: "Add the agents you use.")
        case .ready: String(localized: "You are ready.")
        case nil: ""
        }
    }

    private var progress: some View {
        HStack(spacing: 5) {
            ForEach(OnboardingState.Step.allCases, id: \.self) { step in
                Capsule().fill(model.onboarding.step == step ? Palette.check : Palette.grey).frame(width: 18, height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Step \((model.onboarding.step?.rawValue ?? 0) + 1) of 3"))
    }

    @ViewBuilder private var content: some View {
        switch model.onboarding.step {
        case .welcome:
            description("See the conversations and files that Claude Code, Codex, and Cursor store on your Mac. Choose what to move to the Trash.")
            VStack(spacing: 10) {
                ForEach(AgentID.allCases) { agent in
                    HStack(spacing: 12) {
                        AgentBadge(agent: agent)
                        Text(agent.displayName).fontWeight(.semibold)
                        Spacer()
                        Text("Conversations and files").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                    .padding(14).paperCard(radius: 10)
                }
            }
            .padding(16).background(Palette.sidebar, in: .rect(cornerRadius: 14))
            OnboardingBenefit(symbol: "chart.bar", title: "See what takes up space", detail: "See storage use for each agent.")
            OnboardingBenefit(symbol: "checklist", title: "Review before you organize", detail: "Only the items you select move to the Trash.")
            note("Your data stays on this Mac. Tana does not send your conversations or files to a server.")
        case .folders:
            description("Choose the folders you want to scan and grant access. You can start with just one agent.")
            ForEach(AgentID.allCases) { agent in
                VStack(alignment: .leading, spacing: 8) {
                    let optional = model.optionalFolders(for: agent)
                    let optionalIDs = Set(optional.compactMap(\.root?.id))
                    let roots = model.roots(for: agent).filter { !optionalIDs.contains($0.id) }
                    if roots.isEmpty {
                        folderRow(agent: agent, root: nil)
                    } else {
                        ForEach(roots) { root in folderRow(agent: agent, root: root) }
                    }
                    if !optional.isEmpty {
                        DisclosureGroup {
                            ForEach(optional, id: \.folder) { folder, root in
                                HStack(spacing: 10) {
                                    Text(RealHome.abbreviate(folder)).font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                                    if case .granted(detected: true) = root?.status {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.okInk)
                                            .accessibilityLabel("Access granted")
                                    }
                                    Spacer()
                                    Button(root == nil ? String(localized: "Select Folder…") : String(localized: "Select Again…")) {
                                        chooseFolder(for: agent, at: folder, replacing: root?.id)
                                    }
                                    .buttonStyle(.plain).foregroundStyle(Palette.link)
                                }
                            }
                        } label: {
                            Text("Optional folders (\(optional.count))").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        }
                    }
                    if let notice = notices[agent], notice.isError {
                        Text(notice.message).font(.system(size: 12)).foregroundStyle(Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .padding(16).paperCard(radius: 12)
            }
            Button("Add a folder in another location…") { addsFolder = true }
                .buttonStyle(.plain).foregroundStyle(Palette.link)
            note("The macOS folder picker shows hidden folders. Tana scans only the folders you select.")
        case .ready:
            description("Start by finding out how much data your agents store. A scan does not move or delete files.")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.grantedRoots) { root in
                    HStack(spacing: 12) {
                        AgentBadge(agent: root.agent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(root.agent.displayName).fontWeight(.semibold)
                            Text(RealHome.abbreviate(root.url)).font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                                .help(RealHome.abbreviate(root.url))
                        }
                        Spacer()
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.okInk)
                            .accessibilityLabel("Access granted")
                    }
                }
            }
            .padding(16).paperCard(radius: 12)
            OnboardingBenefit(symbol: "checklist", title: "Review before you organize", detail: "Only the items you select move to the Trash.")
            OnboardingBenefit(symbol: "arrow.uturn.backward", title: "Put moved items back", detail: "Restore items for 30 days, while they remain in the Trash.")
        case nil: EmptyView()
        }
    }

    private func folderRow(agent: AgentID, root: RootEntry?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                AgentBadge(agent: agent)
                Text(agent.displayName).fontWeight(.semibold)
                Spacer()
                Button(root == nil ? String(localized: "Select Folder…") : String(localized: "Select Again…")) {
                    chooseFolder(for: agent, replacing: root?.id)
                }
                .buttonStyle(SweepButtonStyle(height: 32, padding: 12, radius: 8, size: 12))
                .accessibilityLabel(String(localized: "Select a folder for \(agent.displayName)"))
            }
            Text(root?.url.map(RealHome.abbreviate) ?? AgentFolders.suggested(for: agent) ?? "—")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.muted)
                .lineLimit(1).truncationMode(.middle)
            if let root {
                switch root.status {
                case .granted(detected: true):
                    Label("Access granted", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.okInk)
                        .font(.system(size: 12))
                case .granted(detected: false):
                    Text("Not an agent data folder — not scanned").foregroundStyle(Palette.warnInk).font(.system(size: 12))
                case .needsReselect(let message):
                    Text(message).foregroundStyle(Palette.danger).font(.system(size: 12))
                }
            } else {
                Text("Access not granted").foregroundStyle(Palette.muted).font(.system(size: 12))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if model.onboarding.step != .welcome {
                Button("Back") { model.onboarding.back() }
                    .buttonStyle(SweepButtonStyle())
            }
            if model.onboarding.step != .ready {
                Button("Set up later") { model.completeOnboarding(startScan: false) }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            Button(primaryTitle) {
                if model.onboarding.step == .ready {
                    model.completeOnboarding(startScan: true)
                } else {
                    model.onboarding.next(hasAccess: !model.grantedRoots.isEmpty)
                }
            }
            .buttonStyle(SweepButtonStyle(prominent: true, height: 42, padding: 18))
            .keyboardShortcut(.defaultAction)
            .disabled(model.onboarding.step != .welcome && model.grantedRoots.isEmpty)
        }
    }

    private var primaryTitle: String {
        switch model.onboarding.step {
        case .welcome: String(localized: "Get started")
        case .folders: String(localized: "Next")
        case .ready: String(localized: "Start first scan")
        case nil: ""
        }
    }

    private func chooseFolder(for agent: AgentID, at folder: URL? = nil, replacing rootID: UUID? = nil) {
        if let notice = model.addFolder(for: agent, at: folder, replacing: rootID, showsNotice: false) {
            notices[agent] = notice
        }
    }

    private func description(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 14)).foregroundStyle(Palette.body).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Palette.body).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.strip, in: .rect(cornerRadius: 10))
    }
}

private struct OnboardingBenefit: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Palette.check).frame(width: 22).padding(.top, 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
extension OnboardingState {
    static func runChecks() {
        for completed in [false, true] {
            for saved in [false, true] {
                let state = Self(completed: completed, hasSavedFolders: saved)
                precondition((state.step == .welcome) == (!completed && !saved))
            }
        }
        var state = Self(completed: false, hasSavedFolders: false)
        state.back()
        precondition(state.step == .welcome)
        state.showFolders()
        precondition(state.step == .folders)
        state.back()
        precondition(state.step == .welcome)
        state.next(hasAccess: false)
        precondition(state.step == .folders)
        state.next(hasAccess: false)
        precondition(state.step == .folders)
        state.next(hasAccess: true)
        precondition(state.step == .ready)
        state.back()
        precondition(state.step == .folders)
        state.back()
        precondition(state.step == .welcome)
        for step in Step.allCases {
            var skipped = Self(completed: false, hasSavedFolders: false)
            while skipped.step != step { skipped.next(hasAccess: true) }
            skipped.finish()
            precondition(skipped.step == nil)
            skipped.next(hasAccess: true)
            skipped.back()
            skipped.showFolders()
            precondition(skipped.step == nil)
        }
        precondition(Self(completed: true, hasSavedFolders: false).step == nil)
        for saved in [false, true] {
            var reopened = Self(completed: true, hasSavedFolders: saved)
            reopened.restart()
            precondition(reopened.step == .welcome)
            reopened.next(hasAccess: saved)
            precondition(reopened.step == .folders)
            reopened.finish()
            precondition(reopened.step == nil)
        }
        print("PASS: onboarding entry, access gate, back, skip, completion, relaunch policy, and manual reopen")
    }
}
#endif
