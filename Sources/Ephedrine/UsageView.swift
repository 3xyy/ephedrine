import Cocoa
import EphedrineCore

/// Custom menu row for Claude usage: one horizontal bar per limit (session,
/// weekly, per-model like "Fable only"). Clicking refreshes in place WITHOUT
/// closing the menu (view-based items don't auto-dismiss), and it redraws
/// live when the async fetch returns.
final class UsageView: NSView {
    struct Row: Equatable {
        let label: String     // "Session (5h)"
        let percent: Double
        let detail: String    // "38% · resets 1:10 AM"
        let level: UsageLevel
        var pace: Double? = nil      // 0...1 of the window gone by: a marker on the bar
        var paceText: String? = nil  // "Now: 4 hr 21 min of 5 hr · runs out about 2:10 AM"
    }

    var onClick: (() -> Void)?
    private var rows: [Row] = []
    private var status = ""
    private var message: String? = "Loading…"
    private var hovered = false

    private static let topPad: CGFloat = 4
    private static let headerH: CGFloat = 22
    private static let rowLabelH: CGFloat = 15
    private static let rowGap: CGFloat = 9
    private static let rowH: CGFloat = 25
    private static let paceH: CGFloat = 14   // the "Now: …" line under a bar

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: Self.height(rows: [])))
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private static func rowHeight(_ r: Row) -> CGFloat { rowH + (r.paceText == nil ? 0 : paceH) }

    private static func height(rows: [Row]) -> CGFloat {
        topPad + headerH + (rows.isEmpty ? 17 : 5 + rows.map(rowHeight).reduce(0, +) + CGFloat(rows.count - 1) * rowGap) + 6
    }

    func update(rows: [Row], status: String, message: String?) {
        guard rows != self.rows || status != self.status || message != self.message else { return }   // asked every tick while the menu is open
        self.rows = rows; self.status = status; self.message = message
        let h = Self.height(rows: message == nil ? rows : [])
        if frame.height != h { setFrameSize(NSSize(width: MenuMetrics.width, height: h)) }
        setAccessibilityLabel(message ?? rows.map { "\($0.label) \($0.detail)" + ($0.paceText.map { ", \($0)" } ?? "") }
            .joined(separator: ", "))
        needsDisplay = true
    }

    private func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
        ])
    }

    private func barColor(_ level: UsageLevel) -> NSColor {
        switch level {
        case .normal:   return claudeOrange
        case .warning:  return menuWarningColor
        case .critical: return .systemRed
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if hovered {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let x = MenuMetrics.inset, w = bounds.width - 2 * MenuMetrics.inset

        // header: "Claude usage" ………… "↻ click to refresh"
        let hy = Self.topPad + Self.headerH / 2
        let title = text("Usage", size: 12, weight: .semibold, color: .labelColor)
        title.draw(at: NSPoint(x: x, y: hy - title.size().height / 2))
        let st = text(status, size: 11, color: .tertiaryLabelColor)
        var sx = x + w - st.size().width
        st.draw(at: NSPoint(x: sx, y: hy - st.size().height / 2))
        let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor]))
        if !status.isEmpty, let arrow = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            sx -= arrow.size.width + 4
            arrow.draw(in: NSRect(x: sx, y: hy - arrow.size.height / 2, width: arrow.size.width, height: arrow.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let top0 = Self.topPad + Self.headerH
        if let m = message {
            text(m, size: 12, color: .secondaryLabelColor).draw(at: NSPoint(x: x, y: top0 + 1))
            return
        }
        var top = top0 + 5
        for r in rows {
            defer { top += Self.rowHeight(r) + Self.rowGap }
            text(r.label, size: 12, color: .labelColor).draw(at: NSPoint(x: x, y: top))
            let d = text(r.detail, size: 11, color: .secondaryLabelColor)
            d.draw(at: NSPoint(x: x + w - d.size().width, y: top + 1))

            let track = NSRect(x: x, y: top + Self.rowLabelH + 5, width: w, height: 5)
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).fill()
            let frac = CGFloat(min(max(r.percent, 0), 100) / 100)
            if frac > 0 {
                var fill = track; fill.size.width = max(track.height, track.width * frac)
                barColor(r.level).setFill()
                NSBezierPath(roundedRect: fill, xRadius: 2.5, yRadius: 2.5).fill()
            }
            // Where "now" is in the window: use ahead of the marker is ahead of pace.
            if let p = r.pace {
                let mx = track.minX + track.width * CGFloat(min(max(p, 0), 1))
                let tick = NSRect(x: min(max(mx - 1, track.minX), track.maxX - 2), y: track.midY - 5, width: 2, height: 10)
                NSColor.labelColor.setFill()
                NSBezierPath(roundedRect: tick, xRadius: 1, yRadius: 1).fill()
            }
            if let t = r.paceText {
                text(t, size: 10, color: .tertiaryLabelColor).draw(at: NSPoint(x: x, y: track.maxY + 3))
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hovered = false; needsDisplay = true }
    override func mouseUp(with e: NSEvent) { onClick?() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}
