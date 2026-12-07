import SwiftUI
import Charts
import ServiceManagement

// MARK: - Series colors

/// One fixed color per tool, stepped separately for light and dark surfaces.
enum Series {
    static func color(_ tool: String, _ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch tool {
        case Tool.claude: return Color(hex: dark ? 0xE76624 : 0xF47230)
        default: return Color(hex: dark ? 0x338CED : 0x257DE0)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Formatting

enum Fmt {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = pattern
        return f
    }
    private static let clockOnly = formatter("a h:mm")
    private static let dayClock = formatter("M월 d일 a h:mm")
    private static let resetDate = formatter("M월 d일 (E) a h:mm")
    private static let axisDay = formatter("d(E)")
    private static let longDay = formatter("M월 d일 (E)")

    static func clock(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? clockOnly.string(from: d) : dayClock.string(from: d)
    }

    static func axis(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "오늘" : axisDay.string(from: d)
    }

    static func day(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "오늘" : longDay.string(from: d)
    }

    static func reset(_ r: Date?, now: Date) -> String? {
        guard let r else { return nil }
        let s = Int(r.timeIntervalSince(now))
        if s <= 0 { return "리셋됨" }
        if s < 86_400 {
            let h = s / 3600, m = (s % 3600) / 60
            return h > 0 ? "\(h)시간 \(m)분 후 리셋" : "\(max(m, 1))분 후 리셋"
        }
        return resetDate.string(from: r) + " 리셋"
    }

    static func tokens(_ n: Int) -> String {
        let v = Double(n)
        func short(_ x: Double, _ unit: String) -> String {
            // One decimal only where it carries information: 1.2M, but 4M and 12M.
            let showDecimal = x < 10 && (x * 10).rounded() != x.rounded() * 10
            return String(format: showDecimal ? "%.1f%@" : "%.0f%@", x, unit)
        }
        switch v {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return short(v / 1_000, "K")
        case ..<1_000_000_000: return short(v / 1_000_000, "M")
        default: return short(v / 1_000_000_000, "B")
        }
    }
}

// MARK: - Popover

struct PopoverView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 14) {
                header
                if store.claude.installed {
                    ToolSection(tool: Tool.claude, state: store.claude, now: context.date,
                                observedLabel: { "마지막 사용 \(Fmt.clock($0))" })
                    Divider()
                }
                if store.codex.installed {
                    ToolSection(tool: Tool.codex, state: store.codex, now: context.date,
                                observedLabel: { "마지막 사용 \(Fmt.clock($0))" })
                    Divider()
                }
                if !store.claude.installed && !store.codex.installed {
                    Text("이 Mac에서 Claude Code나 Codex 기록을 찾지 못했습니다 (~/.claude, ~/.codex 폴더 없음).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                }
                if !store.days.isEmpty {
                    TokenChart(days: store.days)
                    Divider()
                }
                FooterView(store: store)
            }
            .padding(16)
        }
        .frame(width: 340)
    }

    private var header: some View {
        HStack {
            Text("사용량").font(.headline)
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            }
            Button {
                store.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("새로고침")
            .accessibilityLabel("새로고침")
        }
    }
}

struct ToolSection: View {
    let tool: String
    let state: ToolState
    let now: Date
    let observedLabel: (Date) -> String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Series.color(tool, scheme)).frame(width: 8, height: 8)
                Text(tool).font(.subheadline.weight(.semibold))
                if let plan = state.limits?.plan, !plan.isEmpty {
                    Text(plan.capitalized)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                Spacer()
                if let at = state.limits?.observedAt {
                    Text(observedLabel(at)).font(.caption).foregroundStyle(.secondary)
                }
            }

            if let limits = state.limits {
                if let w = limits.fiveHour {
                    LimitRow(name: "5시간", window: w, color: Series.color(tool, scheme), now: now)
                }
                if let w = limits.weekly {
                    LimitRow(name: "주간", window: w, color: Series.color(tool, scheme), now: now)
                }
                ForEach(limits.extras) { extra in
                    LimitRow(name: extra.name, window: extra.window, color: Series.color(tool, scheme), now: now)
                }
            }

            if let message = state.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if state.limits == nil {
                Text("불러오는 중").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct LimitRow: View {
    let name: String
    let window: LimitWindow
    let color: Color
    let now: Date

    private let nameWidth: CGFloat = 72

    var body: some View {
        let percent = window.effectivePercent(at: now)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(name).font(.caption).frame(width: nameWidth, alignment: .leading)
                Meter(fraction: percent / 100, color: color).frame(height: 6)
                Text("\(Int(percent.rounded()))%")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .frame(width: 38, alignment: .trailing)
            }
            if let reset = Fmt.reset(window.resetsAt, now: now) {
                Text(reset)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, nameWidth + 8)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct Meter: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let f = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                if f > 0 {
                    Capsule().fill(color).frame(width: max(geo.size.height, geo.size.width * f))
                }
            }
        }
    }
}

// MARK: - Daily token chart

struct TokenChart: View {
    let days: [DayTokens]
    // `State` is used as a plain type: the `@State` macro needs Xcode's macro plugin,
    // which Command Line Tools do not ship.
    private let hovered = State<Date?>(initialValue: nil)
    @Environment(\.colorScheme) private var scheme

    private var selectedDay: Date? {
        hovered.wrappedValue.map { Calendar.current.startOfDay(for: $0) }
    }

    /// Only the tools present in the data, in their fixed order, so colors never shift.
    private var tools: [String] {
        [Tool.claude, Tool.codex].filter { tool in days.contains { $0.tool == tool } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("최근 7일 토큰").font(.subheadline.weight(.semibold))
                Spacer()
                Text("입력 + 출력, 캐시 읽기 제외").font(.caption).foregroundStyle(.secondary)
            }
            readout
            chart.frame(height: 130)
        }
    }

    /// Doubles as the legend: names each series beside its color, with the hovered
    /// day's values (today's when nothing is hovered).
    private var readout: some View {
        let day = selectedDay ?? Calendar.current.startOfDay(for: Date())
        let value = { (tool: String) in days.first { $0.day == day && $0.tool == tool }?.tokens ?? 0 }
        return HStack(spacing: 14) {
            Text(Fmt.day(day)).foregroundStyle(.secondary)
            ForEach(tools, id: \.self) { tool in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Series.color(tool, scheme)).frame(width: 8, height: 8)
                    Text(tool)
                    Text(Fmt.tokens(value(tool))).monospacedDigit().fontWeight(.medium)
                }
            }
        }
        .font(.caption)
    }

    private var chart: some View {
        Chart {
            if let day = selectedDay {
                RectangleMark(x: .value("날짜", day, unit: .day))
                    .foregroundStyle(Color.primary.opacity(0.06))
            }
            ForEach(days) { d in
                BarMark(x: .value("날짜", d.day, unit: .day), y: .value("토큰", d.tokens))
                    .foregroundStyle(by: .value("도구", d.tool))
                    .position(by: .value("도구", d.tool), axis: .horizontal, span: .ratio(0.8))
                    .cornerRadius(2)
            }
        }
        .chartForegroundStyleScale(domain: tools, range: tools.map { Series.color($0, scheme) })
        .chartLegend(.hidden)
        .chartXSelection(value: hovered.projectedValue)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        Text(Fmt.axis(date))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let n = value.as(Double.self) {
                        Text(Fmt.tokens(Int(n)))
                    }
                }
            }
        }
    }
}

// MARK: - Footer

struct FooterView: View {
    @ObservedObject var store: UsageStore
    private let launchAtLogin = State(initialValue: SMAppService.mainApp.status == .enabled)
    private let failure = State<String?>(initialValue: nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.claude.installed || store.codex.installed {
                HStack(spacing: 12) {
                    Text("메뉴바에 표시").foregroundStyle(.secondary)
                    if store.claude.installed {
                        Toggle(Tool.claude, isOn: $store.showClaudeInMenuBar).toggleStyle(.checkbox)
                    }
                    if store.codex.installed {
                        Toggle(Tool.codex, isOn: $store.showCodexInMenuBar).toggleStyle(.checkbox)
                    }
                    Spacer()
                }
                .font(.caption)
            }
            HStack {
                Toggle("로그인 시 실행", isOn: Binding(get: { launchAtLogin.wrappedValue }, set: setLaunchAtLogin))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
            }
            .font(.caption)
            if let message = failure.wrappedValue {
                Text(message).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            failure.wrappedValue = nil
        } catch {
            failure.wrappedValue = "설정하지 못했습니다: \(error.localizedDescription)"
        }
        launchAtLogin.wrappedValue = SMAppService.mainApp.status == .enabled
    }
}
