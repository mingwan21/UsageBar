import AppKit

/// Draws the menu bar graphic: per tool a letter, a thick bar for the 5-hour limit,
/// a thin bar under it for the weekly limit, and the 5-hour percentage.
/// It is a template image, so macOS tints it to match the menu bar.
enum MenuBarIcon {
    struct Entry {
        var name: String
        var label: String
        var fiveHour: Double?
        var weekly: Double?
    }

    private static let height: CGFloat = 18
    private static let barWidth: CGFloat = 28
    private static let fiveHourBar: CGFloat = 5
    private static let weeklyBar: CGFloat = 3
    private static let barGap: CGFloat = 2
    private static let innerGap: CGFloat = 3
    private static let blockGap: CGFloat = 9

    private static let labelFont = NSFont.systemFont(ofSize: 11, weight: .bold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

    /// The tools to draw: installed ones the user has not turned off.
    static func entries(claude: ToolState, codex: ToolState,
                        showClaude: Bool, showCodex: Bool, now: Date = Date()) -> [Entry] {
        func entry(_ name: String, _ label: String, _ state: ToolState) -> Entry {
            Entry(name: name, label: label,
                  fiveHour: state.limits?.fiveHour?.effectivePercent(at: now),
                  weekly: state.limits?.weekly?.effectivePercent(at: now))
        }
        var out: [Entry] = []
        if claude.installed && showClaude { out.append(entry(Tool.claude, "C", claude)) }
        if codex.installed && showCodex { out.append(entry(Tool.codex, "X", codex)) }
        return out
    }

    static func image(_ entries: [Entry]) -> NSImage {
        // With nothing to show, keep a small icon so the window can still be opened.
        guard !entries.isEmpty else { return placeholder() }
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.black]
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.black]
        // Reserve room for "100%" so the item does not change width as numbers change.
        let valueWidth = ceil(("100%" as NSString).size(withAttributes: valueAttrs).width)
        let labelWidths = entries.map { ceil(($0.label as NSString).size(withAttributes: labelAttrs).width) }

        var width: CGFloat = 0
        for (i, w) in labelWidths.enumerated() {
            width += w + innerGap + barWidth + innerGap + valueWidth
            if i < entries.count - 1 { width += blockGap }
        }

        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            let barsTop = (height - fiveHourBar - barGap - weeklyBar) / 2
            var x: CGFloat = 0
            for (i, entry) in entries.enumerated() {
                let label = entry.label as NSString
                let labelSize = label.size(withAttributes: labelAttrs)
                label.draw(at: NSPoint(x: x, y: (height - labelSize.height) / 2), withAttributes: labelAttrs)
                x += labelWidths[i] + innerGap

                drawBar(NSRect(x: x, y: barsTop, width: barWidth, height: fiveHourBar), value: entry.fiveHour)
                drawBar(NSRect(x: x, y: barsTop + fiveHourBar + barGap, width: barWidth, height: weeklyBar), value: entry.weekly)
                x += barWidth + innerGap

                let text = entry.fiveHour.map { "\(Int($0.rounded()))%" } ?? "--"
                let value = text as NSString
                let valueSize = value.size(withAttributes: valueAttrs)
                value.draw(at: NSPoint(x: x + valueWidth - valueSize.width, y: (height - valueSize.height) / 2),
                           withAttributes: valueAttrs)
                x += valueWidth + blockGap
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawBar(_ rect: NSRect, value: Double?) {
        let radius = rect.height / 2
        NSColor.black.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        guard let value, value > 0 else { return }
        let fraction = min(value, 100) / 100
        // Keep a sliver visible for small but non-zero usage.
        var fill = rect
        fill.size.width = max(rect.height, rect.width * fraction)
        NSColor.black.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }

    private static func placeholder() -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let symbol = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "UsageBar")
            ?? NSImage(systemSymbolName: "chart.bar", accessibilityDescription: "UsageBar")
        let image = symbol?.withSymbolConfiguration(config) ?? NSImage(size: NSSize(width: 16, height: 16))
        image.isTemplate = true
        return image
    }

    static func accessibilityText(_ entries: [Entry]) -> String {
        guard !entries.isEmpty else { return "UsageBar: 메뉴바에 표시할 도구 없음" }
        return entries.map { e in
            let five = e.fiveHour.map { "5시간 \(Int($0.rounded()))%" } ?? "5시간 정보 없음"
            let week = e.weekly.map { "주간 \(Int($0.rounded()))%" } ?? "주간 정보 없음"
            return "\(e.name): \(five), \(week)"
        }.joined(separator: "; ")
    }
}
