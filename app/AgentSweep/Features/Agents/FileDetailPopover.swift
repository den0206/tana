import AgentSweepCore
import AppKit
import SwiftUI

/// Floating details for one file in the tree tabs.
struct FileDetailPopover: View {
    let artifact: Artifact
    /// Safety as the tree shows it, including the state shared with the file's conversation.
    let safety: SafetyLevel
    let close: () -> Void

    private var badge: (title: String, fill: Color, ink: Color) {
        switch safety {
        case .safe: (String(localized: "Safe to remove"), ItemKind.safe.tint, Palette.limeInk)
        case .unknown: (String(localized: "Not verified"), ItemKind.unverified.tint, Palette.purpleInk)
        case .inUse: (String(localized: "Kept · In use"), Palette.chip, Palette.body)
        case .protected, .review: (String(localized: "Kept"), Palette.chip, Palette.body)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(artifact.displayName).font(.system(size: 15, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.muted)
                        .frame(width: 28, height: 28).background(Palette.rowActive, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain).accessibilityLabel("Close details").keyboardShortcut(.cancelAction)
            }
            Text(badge.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(badge.ink)
                .padding(.horizontal, 9).padding(.vertical, 3).background(badge.fill, in: .rect(cornerRadius: 9))
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
                field(String(localized: "Path")) { Text(RealHome.abbreviate(artifact.url)).font(.system(size: 12, design: .monospaced)) }
                field(String(localized: "Modified")) { Text(artifact.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—") }
                field(String(localized: "Size")) { Text(artifact.sizeBytes.fileSize) }
                field(String(localized: "Rule")) { Text(artifact.classification.ruleID).font(.system(size: 12, design: .monospaced)) }
                field(String(localized: "Moves as")) { Text(moveUnit) }
            }
            .font(.system(size: 13))
            Text("\(artifact.classification.reason) \(activityText)")
                .font(.system(size: 13)).foregroundStyle(Color(hex: 0x3d3c37)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([artifact.url]) }
                .buttonStyle(FullWidthButtonStyle())
        }
        .padding(18)
        .frame(width: 340)
        .background(Palette.card, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.ring) }
        .shadow(color: Palette.ink.opacity(0.18), radius: 25, y: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File details")
    }

    private func field(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(title).foregroundStyle(Palette.muted).frame(width: 74, alignment: .leading)
            value().fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var moveUnit: String {
        guard safety == .safe || safety == .unknown else { return String(localized: "Never moved") }
        let components = artifact.relativePath.split(separator: "/").map(String.init)
        let directory = AgentProviders.all[artifact.agent]?.cleanupDirectory(for: artifact.classification, components: components)
        return directory.map { $0.joined(separator: "/") + String(localized: "/ (whole folder)") } ?? String(localized: "This file only")
    }

    private var activityText: String {
        switch artifact.activity {
        case .active: String(localized: "Changed recently, or the agent holds a lock on it. It cannot be moved yet.")
        case .notApplicable:
            artifact.classification.quietPeriod == nil
                ? String(localized: "No activity check applies to this item.")
                : String(localized: "Unchanged for the required quiet period, and no lock is held. This does not prove the agent has quit.")
        }
    }
}

private struct FullWidthButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(Palette.card, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line) }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}
