import TanaCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// Paper Lime: light appearance for this release.
enum Palette {
    static let paper = Color(hex: 0xf7f6f2)
    static let sidebar = Color(hex: 0xefede6)
    static let navSelected = Color(hex: 0xe3e8d2)
    static let card = Color.white
    /// Button borders.
    static let line = Color(hex: 0xe2dfd6)
    /// Card outlines and pane dividers.
    static let ring = Color(hex: 0xe8e5dd)
    /// Row separators inside cards.
    static let hair = Color(hex: 0xf1f0eb)
    static let chip = Color(hex: 0xeeece6)
    static let strip = Color(hex: 0xfaf9f6)
    static let rowActive = Color(hex: 0xf2f1ec)

    static let ink = Color(hex: 0x17181b)
    static let body = Color(hex: 0x4a4943)
    static let muted = Color(hex: 0x66655f)
    static let faint = Color(hex: 0x8f8e87)
    static let disabled = Color(hex: 0xb9b6ad)
    static let grey = Color(hex: 0xd6d3ca)
    static let greyBorder = Color(hex: 0xc9c5ba)

    static let lime = Color(hex: 0xc8f560)
    static let limeInk = Color(hex: 0x2f5200)
    static let link = Color(hex: 0x4a7a00)
    static let bubbleSelected = Color(hex: 0xe2f2b8)
    static let check = Color(hex: 0x5e9600)
    static let green = Color(hex: 0x7cb518)
    static let okInk = Color(hex: 0x3f7a00)
    static let okFill = Color(hex: 0xf0f5df)
    static let safeRow = Color(hex: 0xf5f9ea)

    static let orange = Color(hex: 0xe08a00)
    static let warnInk = Color(hex: 0xa35800)
    static let warnText = Color(hex: 0x6f3d00)
    static let warnFill = Color(hex: 0xfdf4e6)

    static let purple = Color(hex: 0x8e63e0)
    static let purpleCheck = Color(hex: 0x7a4fd0)
    static let purpleInk = Color(hex: 0x5b2e94)
    static let purpleFill = Color(hex: 0xf6f1fd)
    static let purpleRing = Color(hex: 0xddd0f5)
    static let purpleRow = Color(hex: 0xf8f4fe)

    static let danger = Color(hex: 0xb42318)
    static let dangerDot = Color(hex: 0xd92d20)
    static let dangerFill = Color(hex: 0xfdecea)

    /// Row separators in lists and tables, lighter than `hair`.
    static let rowHair = Color(hex: 0xf6f5f1)
    static let listHair = Color(hex: 0xf3f2ee)
    /// Long body text in popovers.
    static let prose = Color(hex: 0x3d3c37)
    static let placeholder = Color(hex: 0xa8a499)
    static let barDimmed = Color(hex: 0xe6e3da)
    static let selectedMeta = Color(hex: 0x4a6a12)

    /// Project avatars follow the list order; `unknownProject` marks a project without a path.
    static let projectTints = [Color(hex: 0xe2f2b8), Color(hex: 0xfbe3c2), Color(hex: 0xe2dcf7), Color(hex: 0xd6ecf7)]
    static let unknownProject = Color(hex: 0xeeece6)

    /// Heat map levels, from no change to the most.
    static let heatMap = [
        Color(hex: 0xeeede7), Color(hex: 0xe2efc9), Color(hex: 0xbbdb87), Color(hex: 0x8fbc48), Color(hex: 0x578820),
    ]

    static func sessionPart(_ kind: SessionPartKind) -> (bar: Color, tint: Color) {
        switch kind {
        case .transcript, .rollout: (Color(hex: 0xe08a00), Color(hex: 0xfdf0dc))
        case .subagents: (Color(hex: 0xd9a63a), Color(hex: 0xfbf4e2))
        case .toolResults, .generatedImages: (Color(hex: 0x4e7bea), Color(hex: 0xe9effc))
        case .fileHistory: (Color(hex: 0x8e63e0), Color(hex: 0xf1ecfb))
        case .sessionEnvironment, .other: (Color(hex: 0x8f8e87), Color(hex: 0xefeee9))
        }
    }
}

/// What a row moves: drives the dot and tile colours shared by tabs, the review sheet and Recently moved.
enum ItemKind {
    case conversation, safe, unverified, kept

    var dot: Color {
        switch self {
        case .conversation: Palette.orange
        case .safe: Palette.green
        case .unverified: Palette.purple
        case .kept: Palette.disabled
        }
    }

    var tint: Color {
        switch self {
        case .conversation: Color(hex: 0xfdf0dc)
        case .safe: Color(hex: 0xeef5dc)
        case .unverified: Color(hex: 0xf1ecfb)
        case .kept: Color(hex: 0xefeee9)
        }
    }
}

struct KindTile: View {
    let kind: ItemKind
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(kind.tint).frame(width: 22, height: 22)
            .overlay { RoundedRectangle(cornerRadius: 2).fill(kind.dot).frame(width: 8, height: 8) }
            .accessibilityHidden(true)
    }
}

/// Which agent a row belongs to.
struct AgentBadge: View {
    let agent: AgentID
    var body: some View {
        Image(agent.iconName).resizable().interpolation(.high).scaledToFit()
            .frame(width: 18, height: 18).frame(width: 22, height: 22)
            .help(agent.displayName)
            .accessibilityLabel(agent.displayName)
    }
}

struct SweepButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false
    var height: CGFloat = 38
    var padding: CGFloat = 16
    var radius: CGFloat = 9
    var size: CGFloat = 14
    var weight: Font.Weight = .semibold
    var foreground = Palette.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: weight))
            .lineLimit(1)
            .padding(.horizontal, padding)
            .frame(height: height)
            .foregroundStyle(prominent ? (isEnabled ? Palette.paper : Palette.muted) : (isEnabled ? foreground : Palette.disabled))
            .background(prominent ? (isEnabled ? Palette.ink : Palette.grey) : Palette.card, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Palette.line, lineWidth: prominent ? 0 : 1) }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(.rect(cornerRadius: radius))
    }
}

extension View {
    /// White card with a hairline outline; content is clipped to the corners.
    func paperCard(radius: CGFloat = 14, ring: Color = Palette.ring, lineWidth: CGFloat = 1) -> some View {
        background(Palette.card)
            .clipShape(.rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(ring, lineWidth: lineWidth) }
    }

    func hairline(_ color: Color = Palette.hair) -> some View {
        overlay(alignment: .bottom) { color.frame(height: 1) }
    }
}

struct WarningBanner: View {
    let text: String
    var radius: CGFloat = 10

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.warnInk).accessibilityHidden(true)
            // No vertical fixedSize: outside a scroll view it inflates the window's minimum height.
            Text(text).lineSpacing(3)
        }
        .foregroundStyle(Palette.warnText)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warnFill, in: .rect(cornerRadius: radius))
    }
}

/// One source of truth for tree and conversation checks, with mixed state for folders.
struct SelectionBox: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let ids: Set<CleanupGroup.ID>
    var label = String(localized: "Select to move to the Trash")
    /// Conversations use a 24pt circle, file trees an 18pt square.
    var round = false
    var accent = Palette.check

    var body: some View {
        let ticked = ids.intersection(model.cleanupSelection).count
        let side: CGFloat = round ? 24 : 18
        let shape = RoundedRectangle(cornerRadius: round ? 12 : 5)
        Button {
            if ticked == ids.count { model.cleanupSelection.subtract(ids) }
            else { model.cleanupSelection.formUnion(ids) }
        } label: {
            shape.fill(ticked == 0 ? Palette.card : accent)
                .overlay { shape.strokeBorder(ticked == 0 ? Palette.greyBorder : accent, lineWidth: round ? 2 : 1.5) }
                .overlay {
                    if ticked == ids.count {
                        Image(systemName: "checkmark").font(.system(size: round ? 11 : 9, weight: .black)).foregroundStyle(.white)
                    } else if ticked > 0 {
                        Capsule().fill(.white).frame(width: 8, height: 2)
                    }
                }
                .frame(width: side, height: side)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: ticked)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(ids.isEmpty || model.isScanning || model.cleanup != nil)
        .accessibilityLabel(label)
        .accessibilityValue(ticked == 0 ? String(localized: "Not selected") : ticked == ids.count ? String(localized: "Selected") : String(localized: "Partly selected"))
        .help(label)
    }
}

extension Date {
    var dayStamp: String { formatted(Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)) }
    /// "Oct 3", or "Today".
    var shortDay: String {
        Calendar.current.isDateInToday(self) ? String(localized: "Today") : formatted(.dateTime.month(.abbreviated).day())
    }
    var clock: String { formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
}

extension Int64 {
    var fileSize: String { formatted(.byteCount(style: .file)) }
}
