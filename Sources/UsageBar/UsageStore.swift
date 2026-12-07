import Foundation
import Combine

// MARK: - Models

/// One rate-limit window, e.g. the 5-hour or the weekly limit.
struct LimitWindow: Equatable, Sendable {
    var percent: Double
    var resetsAt: Date?

    /// Once the reset time has passed the window is empty, even if no newer data arrived.
    func effectivePercent(at now: Date = Date()) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return percent
    }
}

struct NamedWindow: Equatable, Sendable, Identifiable {
    var name: String
    var window: LimitWindow
    var id: String { name }
}

struct ToolLimits: Equatable, Sendable {
    var fiveHour: LimitWindow?
    var weekly: LimitWindow?
    var extras: [NamedWindow] = []
    var plan: String?
    /// When these numbers were observed (API response time, or the log event time).
    var observedAt: Date
}

struct ToolState: Equatable, Sendable {
    /// False when the tool's folder is not on this Mac; the tool is then hidden.
    var installed = true
    var limits: ToolLimits?
    var message: String?
}

struct DayTokens: Identifiable, Equatable {
    var day: Date
    var tool: String
    var tokens: Int
    var id: String { "\(tool)-\(day.timeIntervalSince1970)" }
}

enum Tool {
    static let claude = "Claude Code"
    static let codex = "Codex"
}

// MARK: - Store

@MainActor
final class UsageStore: ObservableObject {
    private enum Keys {
        static let showClaude = "showClaudeInMenuBar"
        static let showCodex = "showCodexInMenuBar"
    }

    @Published private(set) var claude = ToolState(installed: ClaudeSetup.isInstalled)
    @Published private(set) var codex = ToolState(installed: CodexLogReader.isInstalled)
    @Published private(set) var days: [DayTokens] = []
    @Published private(set) var isRefreshing = false

    /// Menu bar visibility per tool, kept across launches. The window shows every installed tool.
    @Published var showClaudeInMenuBar = UserDefaults.standard.object(forKey: Keys.showClaude) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showClaudeInMenuBar, forKey: Keys.showClaude) }
    }
    @Published var showCodexInMenuBar = UserDefaults.standard.object(forKey: Keys.showCodex) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCodexInMenuBar, forKey: Keys.showCodex) }
    }

    private let scanner = LogScanner()
    private var timer: Timer?
    private var scanning = false

    /// Everything comes from local files, so a one-minute timer is cheap.
    private let scanInterval: TimeInterval = 60

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: scanInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Re-reads the local files. Called by the timer, on opening the window, and by the button.
    func refresh() {
        guard !scanning else { return }
        scanning = true
        isRefreshing = true
        Task {
            await scanLogs()
            scanning = false
            isRefreshing = false
        }
    }

    func scanLogs() async {
        let snap = await scanner.scan()
        claude = snap.claude
        codex = snap.codex

        let tools = [(Tool.claude, claude.installed, snap.claudeDaily),
                     (Tool.codex, codex.installed, snap.codexDaily)].filter { $0.1 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var out: [DayTokens] = []
        for back in (0..<7).reversed() {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            for (tool, _, daily) in tools {
                out.append(DayTokens(day: day, tool: tool, tokens: daily[day] ?? 0))
            }
        }
        days = out
    }
}

// MARK: - Log scanning

actor LogScanner {
    struct Snapshot: Sendable {
        var claude: ToolState
        var codex: ToolState
        var claudeDaily: [Date: Int]
        var codexDaily: [Date: Int]
    }

    private let claudeLogs = ClaudeLogReader()
    private let codexLogs = CodexLogReader()

    func scan() -> Snapshot {
        let now = Date()
        let claudeDaily = claudeLogs.scan(now: now)
        let codexResult = codexLogs.scan(now: now)
        return Snapshot(claude: claudeState(), codex: codexState(limits: codexResult.limits),
                        claudeDaily: claudeDaily, codexDaily: codexResult.daily)
    }

    private func claudeState() -> ToolState {
        guard ClaudeSetup.isInstalled else { return ToolState(installed: false) }
        switch ClaudeLimitsFile.read() {
        case .limits(let limits):
            return ToolState(limits: limits)
        case .unreadable(let reason):
            return ToolState(message: reason)
        case .missing:
            // Without the status line script nothing ever writes the file, so say what is missing.
            return ToolState(message: ClaudeSetup.statusLineConfigured
                ? "아직 저장된 값이 없습니다. Claude Code를 구독(Pro, Max) 계정으로 사용하면 표시됩니다."
                : "Claude 한도를 보려면 Claude Code 상태줄 설정이 필요합니다. UsageBar의 scripts/statusline.sh를 settings.json의 statusLine으로 지정하세요.")
        }
    }

    private func codexState(limits: ToolLimits?) -> ToolState {
        guard CodexLogReader.isInstalled else { return ToolState(installed: false) }
        return ToolState(limits: limits, message: limits == nil
            ? "최근 8일 안에 한도 정보가 담긴 Codex 기록이 없습니다. ChatGPT 계정으로 로그인해 사용하면 표시됩니다."
            : nil)
    }
}

enum LogFiles {
    /// All `.jsonl` files under `roots` modified at or after `cutoff`.
    static func jsonl(under roots: [URL], modifiedAfter cutoff: Date) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        var out: [URL] = []
        // Resolve links first: the enumerator does not descend into a root that is itself a link.
        for root in roots.map({ $0.resolvingSymlinksInPath() }) where fm.fileExists(atPath: root.path) {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
                continue
            }
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate,
                      modified >= cutoff else { continue }
                out.append(url)
            }
        }
        return out
    }
}

enum JSONL {
    /// Calls `body` for every complete line written after `offset` and returns the offset
    /// just past the last complete line, so a half-written last line is read again next time.
    static func readAppendedLines(path: String, offset: UInt64, _ body: (UnsafeRawBufferPointer) -> Void) -> UInt64 {
        guard let handle = FileHandle(forReadingAtPath: path) else { return offset }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return offset }
        let start = offset > end ? 0 : offset  // the file was truncated or replaced
        guard start < end, (try? handle.seek(toOffset: start)) != nil else { return start }

        var consumed = start
        var pending = Data()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            pending.append(chunk)
            let used: Int = pending.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return 0 }
                var i = 0
                while i < raw.count, let newline = memchr(base + i, 0x0A, raw.count - i) {
                    let j = base.distance(to: UnsafeRawPointer(newline))
                    body(UnsafeRawBufferPointer(rebasing: raw[i..<j]))
                    i = j + 1
                }
                return i
            }
            consumed += UInt64(used)
            pending = Data(pending.dropFirst(used))
        }
        return consumed
    }

    /// Byte search, used to skip the many lines that cannot hold usage data before parsing JSON.
    static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.count else { return false }
        return needle.withUnsafeBytes { n in memmem(base, line.count, n.baseAddress, n.count) != nil }
    }

    static func object(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
    }
}

// MARK: - Helpers

enum Paths {
    /// The user's home folder. `USAGEBAR_HOME` points it elsewhere, only for testing
    /// how the app looks with one tool or none (HOME is ignored by macOS here).
    static let home: URL = ProcessInfo.processInfo.environment["USAGEBAR_HOME"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser
}

enum Dates {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        if let d = withFraction.date(from: s) ?? plain.date(from: s) { return d }
        // Microsecond fractions are not accepted by ISO8601DateFormatter: drop the fraction.
        if let dot = s.firstIndex(of: "."),
           let rest = s[s.index(after: dot)...].firstIndex(where: { !$0.isNumber }) {
            return plain.date(from: String(s[..<dot]) + String(s[rest...]))
        }
        return nil
    }

    static func dayStart(_ d: Date) -> Date {
        Calendar.current.startOfDay(for: d)
    }
}

func number(_ v: Any?) -> Double? {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) }
    return nil
}

func intNumber(_ v: Any?) -> Int {
    (v as? NSNumber)?.intValue ?? 0
}
