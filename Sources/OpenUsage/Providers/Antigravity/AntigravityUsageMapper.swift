import Foundation

/// Turns `agy usage --json` output into OpenUsage's metric vocabulary.
///
/// The shared Gemini and non-Gemini (Claude, GPT) pools each have rolling 5-hour and weekly
/// windows. Unknown or disabled buckets are ignored so future CLI additions do not break parsing.
enum AntigravityUsageMapper {
    struct BucketSpec: Sendable {
        let id: String
        let window: String
        let label: String
        let periodMs: Int
    }

    /// The four shared-pool buckets, matched by exact `id` and `window`.
    static let summaryBuckets: [BucketSpec] = [
        BucketSpec(id: "gemini-5h", window: "5h", label: AntigravityMetric.sessionLabel, periodMs: MetricPeriod.sessionMs),
        BucketSpec(id: "gemini-weekly", window: "weekly", label: AntigravityMetric.weeklyLabel, periodMs: MetricPeriod.weekMs),
        BucketSpec(id: "3p-5h", window: "5h", label: AntigravityMetric.claudeLabel, periodMs: MetricPeriod.sessionMs),
        BucketSpec(id: "3p-weekly", window: "weekly", label: AntigravityMetric.claudeWeeklyLabel, periodMs: MetricPeriod.weekMs)
    ]

    static func parseCLIUsage(_ data: Data) throws -> [MetricLine] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        let response: CLIResponse
        do {
            response = try decoder.decode(CLIResponse.self, from: data)
        } catch {
            AppLog.error(LogTag.plugin("antigravity"), "failed to decode agy usage response: \(error.localizedDescription)")
            throw AntigravityError.invalidResponse
        }

        guard response.status == "SUCCESS", response.command.name == "usage" else {
            AppLog.error(LogTag.plugin("antigravity"), "unexpected agy usage status '\(response.status)' / command '\(response.command.name)'")
            throw AntigravityError.invalidResponse
        }

        let reported = response.command.data.groups.flatMap(\.buckets).compactMap(\.line)
        let lines = summaryBuckets.compactMap { spec in reported.first { $0.label == spec.label } }
        guard !lines.isEmpty, lines.count == reported.count else {
            AppLog.error(LogTag.plugin("antigravity"), "agy usage returned \(reported.count) bucket(s), \(lines.count) unique known")
            throw AntigravityError.invalidResponse
        }
        return lines
    }

    static func line(pool: String, fraction: Double, resetTime: Date?, periodMs: Int) -> MetricLine {
        let clamped = max(0, min(1, fraction))
        let used = (1 - clamped) * 100
        return .progress(
            label: pool,
            used: used,
            limit: 100,
            format: .percent,
            resetsAt: resetTime,
            periodDurationMs: periodMs
        )
    }

    // MARK: - Wire types

    private struct CLIResponse: Decodable {
        let status: String
        let command: Command

        struct Command: Decodable {
            let name: String
            let data: Usage
        }

        struct Usage: Decodable {
            let groups: [Group]
        }

        struct Group: Decodable {
            let buckets: [Bucket]
        }
    }

    private struct Bucket: Decodable {
        let line: MetricLine?

        private enum CodingKeys: CodingKey {
            case id, disabled, window, remainingFraction, resetTime
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let id = try fields.decode(String.self, forKey: .id)
            guard let spec = AntigravityUsageMapper.summaryBuckets.first(where: { $0.id == id }),
                  try fields.decodeIfPresent(Bool.self, forKey: .disabled) != true else {
                line = nil
                return
            }

            let remaining = try fields.decode(Double.self, forKey: .remainingFraction)
            guard remaining.isFinite,
                  (0...1).contains(remaining),
                  try fields.decode(String.self, forKey: .window) == spec.window else {
                throw AntigravityError.invalidResponse
            }

            let reset = try fields.decodeIfPresent(String.self, forKey: .resetTime)
                .flatMap { $0.isEmpty ? nil : $0 }
                .flatMap(Self.resetDate)

            line = AntigravityUsageMapper.line(
                pool: spec.label,
                fraction: remaining,
                resetTime: reset,
                periodMs: spec.periodMs
            )
        }

        private static func resetDate(_ text: String) throws -> Date? {
            let timestamp = #/
                ([0-9]{4})-([0-9]{2})-([0-9]{2})T
                (?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?
                (?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])
                /#
            guard let match = text.wholeMatch(of: timestamp),
                  DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
                    .isValidDate(in: Calendar(identifier: .gregorian)),
                  let date = OpenUsageISO8601.date(from: text) else {
                throw AntigravityError.invalidResponse
            }
            // agy reports the Unix epoch for an unused window.
            return date.timeIntervalSince1970 > 0 ? date : nil
        }
    }
}
