import Foundation

/// Reads ~/.codex/sessions rollout logs. Codex writes a `token_count` event after each
/// turn, carrying both token counts and the plan's rate-limit usage at that moment.
final class CodexLogReader {
    struct Result {
        var limits: ToolLimits?
        var daily: [Date: Int]
    }

    private let root = Paths.home.appendingPathComponent(".codex/sessions")

    /// Codex keeps its config and logs in ~/.codex; without it Codex is not used on this Mac.
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: Paths.home
            .appendingPathComponent(".codex").path)
    }
    private static let needle = Array("\"token_count\"".utf8)

    private var offsets: [String: UInt64] = [:]
    private var lastTotal: [String: Int] = [:]
    /// Events already counted, keyed by timestamp and running total; a resumed session
    /// can repeat earlier events in a new file.
    private var counted: [String: Date] = [:]
    private var daily: [Date: Int] = [:]
    private var latest: ToolLimits?

    func scan(now: Date) -> Result {
        let cutoff = now.addingTimeInterval(-8 * 86_400)
        for url in LogFiles.jsonl(under: [root], modifiedAfter: cutoff) {
            let path = url.path
            offsets[path] = JSONL.readAppendedLines(path: path, offset: offsets[path] ?? 0) { line in
                guard JSONL.contains(line, Self.needle) else { return }
                record(line, path: path, cutoff: cutoff)
            }
        }

        let oldest = Dates.dayStart(now.addingTimeInterval(-7 * 86_400))
        daily = daily.filter { $0.key >= oldest }
        counted = counted.filter { $0.value >= oldest }
        if let l = latest, l.observedAt < cutoff { latest = nil }
        return Result(limits: latest, daily: daily)
    }

    private func record(_ line: UnsafeRawBufferPointer, path: String, cutoff: Date) {
        guard let obj = JSONL.object(line),
              let payload = obj["payload"] as? [String: Any],
              payload["type"] as? String == "token_count",
              let stamp = obj["timestamp"] as? String,
              let ts = Dates.parse(stamp) else { return }

        if let info = payload["info"] as? [String: Any],
           let total = info["total_token_usage"] as? [String: Any] {
            let runningTotal = intNumber(total["total_tokens"])
            let key = "\(stamp)|\(runningTotal)"
            // The same total repeated means no new turn happened.
            if lastTotal[path] != runningTotal, counted[key] == nil, ts >= cutoff,
               let last = info["last_token_usage"] as? [String: Any] {
                let freshInput = max(0, intNumber(last["input_tokens"]) - intNumber(last["cached_input_tokens"]))
                let day = Dates.dayStart(ts)
                daily[day, default: 0] += freshInput + intNumber(last["output_tokens"])
                counted[key] = day
            }
            lastTotal[path] = runningTotal
        }

        if let rl = payload["rate_limits"] as? [String: Any],
           (rl["limit_id"] as? String).map({ $0 == "codex" }) ?? true,
           ts >= (latest?.observedAt ?? .distantPast),
           let limits = Self.limits(from: rl, observedAt: ts) {
            latest = limits
        }
    }

    static func limits(from rl: [String: Any], observedAt: Date) -> ToolLimits? {
        var fiveHour: LimitWindow?
        var weekly: LimitWindow?
        for key in ["primary", "secondary"] {
            guard let d = rl[key] as? [String: Any], let used = number(d["used_percent"]) else { continue }
            let resets = number(d["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                ?? number(d["resets_in_seconds"]).map { observedAt.addingTimeInterval($0) }
            let window = LimitWindow(percent: used, resetsAt: resets)
            let minutes = Int(number(d["window_minutes"]) ?? 0)
            if minutes >= 24 * 60 || (minutes == 0 && key == "secondary") {
                weekly = window
            } else {
                fiveHour = window
            }
        }
        guard fiveHour != nil || weekly != nil else { return nil }
        return ToolLimits(fiveHour: fiveHour, weekly: weekly, plan: rl["plan_type"] as? String, observedAt: observedAt)
    }
}
