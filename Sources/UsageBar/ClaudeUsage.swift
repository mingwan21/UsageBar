import Foundation

// MARK: - Token counts from local transcripts

/// Reads ~/.claude/projects transcripts and sums tokens per day.
/// Cache reads are left out: they dwarf everything else and are not new work.
final class ClaudeLogReader {
    private let roots: [URL] = {
        let home = Paths.home
        return [home.appendingPathComponent(".claude/projects"),
                home.appendingPathComponent(".config/claude/projects")]
    }()
    private static let needle = Array("\"output_tokens\"".utf8)

    private var offsets: [String: UInt64] = [:]
    /// Tokens already counted per message. One response is written as several lines,
    /// and a resumed session copies earlier messages into a new file.
    private var counted: [String: (day: Date, tokens: Int)] = [:]
    private var daily: [Date: Int] = [:]

    func scan(now: Date) -> [Date: Int] {
        let cutoff = now.addingTimeInterval(-8 * 86_400)
        for url in LogFiles.jsonl(under: roots, modifiedAfter: cutoff) {
            let path = url.path
            offsets[path] = JSONL.readAppendedLines(path: path, offset: offsets[path] ?? 0) { line in
                guard JSONL.contains(line, Self.needle) else { return }
                record(line, cutoff: cutoff)
            }
        }

        let oldest = Dates.dayStart(now.addingTimeInterval(-7 * 86_400))
        daily = daily.filter { $0.key >= oldest }
        counted = counted.filter { $0.value.day >= oldest }
        return daily
    }

    private func record(_ line: UnsafeRawBufferPointer, cutoff: Date) {
        guard let obj = JSONL.object(line),
              obj["type"] as? String == "assistant",
              let message = obj["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let ts = (obj["timestamp"] as? String).flatMap(Dates.parse),
              ts >= cutoff else { return }

        let tokens = intNumber(usage["input_tokens"])
            + intNumber(usage["cache_creation_input_tokens"])
            + intNumber(usage["output_tokens"])
        guard let key = (message["id"] as? String) ?? (obj["requestId"] as? String) ?? (obj["uuid"] as? String) else {
            return
        }

        if let previous = counted[key] {
            // A later line of the same response may carry the final, larger count.
            guard tokens > previous.tokens else { return }
            daily[previous.day, default: 0] += tokens - previous.tokens
            counted[key] = (previous.day, tokens)
        } else {
            let day = Dates.dayStart(ts)
            daily[day, default: 0] += tokens
            counted[key] = (day, tokens)
        }
    }
}

// MARK: - Plan limits saved by the status line

enum ClaudeSetup {
    private static let home = Paths.home

    /// Claude Code keeps its settings and transcripts in ~/.claude (or ~/.config/claude).
    static var isInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: home.appendingPathComponent(".claude").path)
            || fm.fileExists(atPath: home.appendingPathComponent(".config/claude").path)
    }

    /// Whether Claude Code's status line runs the UsageBar script. Only consulted when no
    /// saved limits exist yet, so a custom script that calls ours still works once it has run.
    static var statusLineConfigured: Bool {
        let url = home.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusLine = obj["statusLine"] as? [String: Any],
              let command = statusLine["command"] as? String else { return false }
        return command.lowercased().contains("usagebar")
    }
}

/// Reads the plan limits that scripts/statusline.sh saves each time Claude Code
/// redraws its status line. No network and no credentials are involved: Claude Code
/// already has these numbers and hands them to the status line command.
enum ClaudeLimitsFile {
    static let url = Paths.home
        .appendingPathComponent(".claude/usagebar/rate_limits.json")

    enum Result {
        case limits(ToolLimits)
        case missing
        case unreadable(String)
    }

    static func read() -> Result {
        guard let data = try? Data(contentsOf: url) else { return .missing }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limits = obj["rate_limits"] as? [String: Any] else {
            return .unreadable("저장 파일 형식을 알 수 없습니다")
        }
        let observedAt = number(obj["captured_at"]).map { Date(timeIntervalSince1970: $0) } ?? Date()

        func window(_ key: String) -> LimitWindow? {
            guard let d = limits[key] as? [String: Any],
                  let used = number(d["used_percentage"]) ?? number(d["utilization"]) else { return nil }
            let resets: Date?
            if let s = d["resets_at"] as? String {
                resets = Dates.parse(s)
            } else {
                // Seconds since 1970; a millisecond value is scaled down.
                resets = number(d["resets_at"]).map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) }
            }
            return LimitWindow(percent: used, resetsAt: resets)
        }

        let fiveHour = window("five_hour")
        let weekly = window("seven_day")
        guard fiveHour != nil || weekly != nil else {
            let keys = limits.keys.sorted().joined(separator: ", ")
            return .unreadable("저장된 한도 형식을 알 수 없습니다 (키: \(keys))")
        }

        var extras: [NamedWindow] = []
        for (key, name) in [("seven_day_opus", "주간 Opus"), ("seven_day_sonnet", "주간 Sonnet")] {
            if let w = window(key) { extras.append(NamedWindow(name: name, window: w)) }
        }
        return .limits(ToolLimits(fiveHour: fiveHour, weekly: weekly, extras: extras, plan: nil, observedAt: observedAt))
    }
}
