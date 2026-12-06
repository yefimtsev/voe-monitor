import Foundation

/// The parts of the community schedule JSON that the app reads.
/// Everything else in the file is ignored, so new or dropped fields there can't break decoding.
public struct ScheduleResponse: Decodable, Sendable {
    /// Time of the last successful scrape.
    public let lastUpdated: Date
    public let fact: FactData

    private enum CodingKeys: String, CodingKey {
        case lastUpdated, fact
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fact = try container.decode(FactData.self, forKey: .fact)

        if let seconds = try? container.decode(Int.self, forKey: .lastUpdated) {
            lastUpdated = Date(timeIntervalSince1970: TimeInterval(seconds))
            return
        }

        let timestamp = try container.decode(String.self, forKey: .lastUpdated)
        let withFractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? withFractionalSeconds.parse(timestamp)) ?? (try? Date.ISO8601FormatStyle().parse(timestamp)) else {
            throw DecodingError.dataCorruptedError(forKey: .lastUpdated, in: container, debugDescription: "Expected an ISO 8601 timestamp.")
        }
        lastUpdated = date
    }
}

/// Outage schedule keyed by day timestamp, then GPV queue, then hour slot.
public struct FactData: Codable, Sendable {
    /// `[dayTimestamp: [gpvKey: [hourSlot: status]]]`
    public let data: [String: [String: [String: String]]]
}
