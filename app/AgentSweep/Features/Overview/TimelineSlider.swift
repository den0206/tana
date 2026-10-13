import AgentSweepCore
import AppKit
import SwiftUI

/// Native keyboard and VoiceOver control; SwiftUI does not expose the slider's knob geometry.
struct TimelineSlider: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var keepDays: Int
    @Binding var knobInset: CGFloat
    let estimate: SweepEstimate

    func makeNSView(context: Context) -> Control {
        let slider = Control(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
        slider.target = slider
        slider.action = #selector(Control.changed)
        slider.isContinuous = true
        slider.trackFillColor = NSColor(Palette.ink)
        slider.setAccessibilityLabel(String(localized: "Days of conversations to keep"))
        return slider
    }

    func updateNSView(_ slider: Control, context: Context) {
        slider.isEnabled = isEnabled
        let end = estimate.canAdjustDays ? estimate.timelinePosition(keepDays: 1) : 1
        slider.doubleValue = estimate.timelinePosition(keepDays: keepDays) / end
        slider.setAccessibilityValue(keepDays <= 1 ? String(localized: "Keep the last 24 hours") : String(localized: "Keep the last \(keepDays) days"))
        slider.onChange = { keepDays = estimate.keepDays(atTimelinePosition: $0 * end) }
        slider.onStep = { step in keepDays = min(max(1, keepDays + step), estimate.maximumKeepDays) }
        slider.onKnobInset = { inset in
            // AppKit lays out during a SwiftUI update; publish the measurement after that update.
            DispatchQueue.main.async {
                if knobInset != inset { knobInset = inset }
            }
        }
        slider.needsLayout = true
    }

    final class Control: NSSlider {
        var onChange: ((Double) -> Void)?
        var onStep: ((Int) -> Void)?
        var onKnobInset: ((CGFloat) -> Void)?

        @objc func changed() { onChange?(doubleValue) }

        override func layout() {
            super.layout()
            if let cell = cell as? NSSliderCell {
                let width = cell.knobRect(flipped: isFlipped).width
                if width > 0 { onKnobInset?(width / 2) }
            }
        }

        override func keyDown(with event: NSEvent) {
            guard isEnabled else { return }
            switch event.keyCode {
            case 123, 125: onStep?(1)
            case 124, 126: onStep?(-1)
            default: super.keyDown(with: event)
            }
        }

        override func accessibilityPerformIncrement() -> Bool {
            guard isEnabled else { return false }
            onStep?(-1)
            return true
        }

        override func accessibilityPerformDecrement() -> Bool {
            guard isEnabled else { return false }
            onStep?(1)
            return true
        }
    }
}
