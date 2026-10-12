import AgentSweepCore
import SwiftUI

/// Paper Lime: light appearance for this release.
enum Palette {
    static let paper = Color(red: 247 / 255, green: 246 / 255, blue: 242 / 255)
    static let sidebar = Color(red: 239 / 255, green: 237 / 255, blue: 230 / 255)
    static let card = Color.white
    static let line = Color(red: 226 / 255, green: 223 / 255, blue: 214 / 255)
    static let ink = Color(red: 23 / 255, green: 24 / 255, blue: 27 / 255)
    static let muted = Color(red: 102 / 255, green: 101 / 255, blue: 95 / 255)
    static let lime = Color(red: 200 / 255, green: 245 / 255, blue: 96 / 255)
    static let limeInk = Color(red: 47 / 255, green: 82 / 255, blue: 0)
    static let bubbleSelected = Color(red: 226 / 255, green: 242 / 255, blue: 184 / 255)
    static let check = Color(red: 74 / 255, green: 122 / 255, blue: 0)
    static let review = Color(red: 143 / 255, green: 82 / 255, blue: 0)
    static let unknown = Color(red: 108 / 255, green: 66 / 255, blue: 176 / 255)

    static func color(for safety: SafetyLevel) -> Color {
        switch safety {
        case .safe: limeInk
        case .review: review
        case .unknown: unknown
        case .protected, .inUse: muted
        }
    }
}

struct SweepButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(prominent ? Palette.paper : Palette.ink)
            .background(prominent ? Palette.ink : Palette.card, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: prominent ? 0 : 1) }
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

struct PaperCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(20)
            .background(Palette.card, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line) }
    }
}

extension View {
    func paperCard() -> some View { modifier(PaperCard()) }
}

struct SafetyBadge: View {
    let safety: SafetyLevel
    var body: some View {
        Label(safety.displayName, systemImage: safety == .inUse || safety == .protected ? "lock.fill" : "circle.fill")
            .font(.caption)
            .foregroundStyle(Palette.color(for: safety))
    }
}

/// One source of truth for tree and conversation checks, with mixed state for folders.
struct SelectionBox: View {
    @Environment(AppModel.self) private var model
    let ids: Set<CleanupGroup.ID>
    var label = "Select to move to the Trash"

    var body: some View {
        let ticked = ids.intersection(model.cleanupSelection).count
        Button {
            if ticked == ids.count { model.cleanupSelection.subtract(ids) }
            else { model.cleanupSelection.formUnion(ids) }
        } label: {
            Image(systemName: ticked == 0 ? "circle" : ticked == ids.count ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(ticked == 0 ? Palette.muted : Palette.check)
                .font(.title3)
        }
        .buttonStyle(.plain)
        .disabled(ids.isEmpty || model.isScanning || model.cleanup != nil)
        .accessibilityLabel(label)
        .accessibilityValue(ticked == 0 ? "Not selected" : ticked == ids.count ? "Selected" : "Partly selected")
        .help(label)
    }
}

extension Date {
    var dayStamp: String { formatted(Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)) }
}
