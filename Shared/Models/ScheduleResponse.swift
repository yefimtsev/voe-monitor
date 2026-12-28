import Foundation

/// A single queue's weekly schedule from the Svitlobot open timetable dataset.
/// Everything else in the file is ignored, so new or dropped fields there can't break decoding.
public struct ScheduleResponse: Decodable, Sendable {
    /// Queue identifier, e.g. `"2.1"`.
    public let group: String
    /// Time the queue's schedule was last updated in the dataset.
    public let lastUpdated: Date
    /// Days in the published week (usually Monday–Sunday; may include next Monday).
    public let days: [Day]

    public struct Day: Decodable, Sendable {
        /// Kyiv wall-clock date as `"YYYY-MM-DD"`.
        public let date: String
        /// 24 hourly slot codes (`0` on, `1` off, `2` off :00–:30, `3` off :30–:00),
        /// or `nil` when that day's schedule has not been published yet.
        public let slots: [Int]?
    }

    private enum CodingKeys: String, CodingKey {
        case group
        case updatedAt = "updated_at"
        case days
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        group = try container.decode(String.self, forKey: .group)
        days = try container.decode([Day].self, forKey: .days)

        let timestamp = try container.decode(String.self, forKey: .updatedAt)
        let withFractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? withFractionalSeconds.parse(timestamp)) ?? (try? Date.ISO8601FormatStyle().parse(timestamp)) else {
            throw DecodingError.dataCorruptedError(forKey: .updatedAt, in: container, debugDescription: "Expected an ISO 8601 timestamp.")
        }
        lastUpdated = date
    }
}
