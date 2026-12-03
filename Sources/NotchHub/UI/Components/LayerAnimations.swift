import AppKit
import SwiftUI

// Loops that run for minutes at a time (a pulsing dot while an agent works, the waveform while
// music plays) are handed to Core Animation, which runs them in the render server. A SwiftUI
// repeatForever animation or animation TimelineView re-lays out the whole notch view on every
// frame instead: measured at about 6% CPU for one pulsing dot.

/// Fades its content between full and `low` opacity, forever, while `active`.
struct LayerPulse<Content: View>: NSViewRepresentable {
    var active: Bool
    var duration: CFTimeInterval
    var low: Float = 0.35
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: content)
        host.wantsLayer = true
        host.sizingOptions = [.intrinsicContentSize]
        return host
    }

    func updateNSView(_ host: NSHostingView<Content>, context: Context) {
        host.rootView = content
        guard let layer = host.layer else { return }
        let animate = active && !reduceMotion
        if animate, layer.animation(forKey: "pulse") == nil {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = low
            pulse.duration = duration
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(pulse, forKey: "pulse")
        } else if !animate {
            layer.removeAnimation(forKey: "pulse")
        }
    }
}

/// Decorative level bars that follow the play state. macOS gives no tap on another app's audio
/// without a capture permission, so they don't show the actual signal.
struct Waveform: View {
    let isPlaying: Bool
    var bars = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WaveformBars(bars: bars, animating: isPlaying && !reduceMotion, raised: isPlaying)
            .frame(width: CGFloat(bars) * 4.5 - 2)
            .accessibilityHidden(true)
    }
}

private struct WaveformBars: NSViewRepresentable {
    let bars: Int
    let animating: Bool
    /// Paused bars sit at a middle height; stopped ones lie flat.
    let raised: Bool

    func makeNSView(context: Context) -> WaveformView { WaveformView(count: bars) }

    func updateNSView(_ view: WaveformView, context: Context) {
        view.update(animating: animating, raised: raised)
    }
}

final class WaveformView: NSView {
    private let bars: [CALayer]
    private var animating = false
    private var raised = false
    static let barWidth: CGFloat = 2.5, spacing: CGFloat = 2, low: CGFloat = 3, high: CGFloat = 14

    init(count: Int) {
        bars = (0..<count).map { _ in
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.withAlphaComponent(0.75).cgColor
            bar.cornerRadius = Self.barWidth / 2
            return bar
        }
        super.init(frame: .zero)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let x = CGFloat(i) * (Self.barWidth + Self.spacing)
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: min(Self.high, bounds.height))
            bar.position = CGPoint(x: x + Self.barWidth / 2, y: bounds.midY)
        }
        CATransaction.commit()
        applyState()
    }

    func update(animating: Bool, raised: Bool) {
        guard animating != self.animating || raised != self.raised else { return }
        (self.animating, self.raised) = (animating, raised)
        applyState()
    }

    /// Each bar scales on its own period and phase, so the row never visibly repeats.
    private func applyState() {
        let rest = (raised ? 0.45 : Self.low / Self.high)
        for (i, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: "level")
            bar.transform = CATransform3DMakeScale(1, rest, 1)
            guard animating else { continue }
            let level = CABasicAnimation(keyPath: "transform.scale.y")
            level.fromValue = Self.low / Self.high
            level.toValue = 1
            level.duration = 0.32 + Double(i % 5) * 0.07
            level.autoreverses = true
            level.repeatCount = .infinity
            level.timeOffset = Double(i) * 0.13
            level.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(level, forKey: "level")
        }
    }
}
