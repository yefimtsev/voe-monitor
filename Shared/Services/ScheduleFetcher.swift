import Foundation

/// Fetches, caches and parses a queue's schedule JSON from Svitlobot's open timetables.
/// Stateless and Sendable — safe to use from widgets, iOS app, and macOS app.
public struct ScheduleFetcher: Sendable {

    private static let baseURL = "https://raw.githubusercontent.com/Svitlobot-official/timetables/main/vinnytsia"

    /// URL for a single Vinnytsia queue's JSON, or `nil` if `queueId` is not a known queue.
    public static func dataURL(for queueId: String) -> URL? {
        guard Queue.isValid(queueId) else { return nil }
        return URL(string: "\(baseURL)/\(queueId).json")
    }

    /// Schedule for one queue, as of a given moment.
    public struct FetchResult: Sendable {
        public let todaySchedule: DaySchedule?
        public let tomorrowSchedule: DaySchedule?
        public let lastUpdated: Date

        public var timeline: OutageTimeline {
            OutageTimeline(days: [todaySchedule, tomorrowSchedule].compactMap { $0 })
        }
    }

    private let cacheDirectory: URL

    public init(cacheDirectory: URL = Self.defaultCacheDirectory) {
        self.cacheDirectory = cacheDirectory
    }

    /// iOS: the App Group container, so the widget reads what the app fetched.
    /// macOS: Caches. The app has no App Group, and touching a group container there triggers a privacy prompt.
    public static var defaultCacheDirectory: URL {
        #if os(iOS)
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConfigManager.appGroupID) {
            return group
        }
        #endif
        return URL.cachesDirectory.appending(path: "VOEMonitor")
    }

    /// Cache file path for `queueId`, or `nil` if `queueId` is not a known queue.
    public func cacheURL(for queueId: String) -> URL? {
        guard Queue.isValid(queueId) else { return nil }
        return cacheDirectory.appending(path: "schedule-\(queueId).json")
    }

    /// Download the schedule for `queueId` and cache it.
    public func fetchResponse(for queueId: String) async throws -> ScheduleResponse {
        guard let url = Self.dataURL(for: queueId) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(ScheduleResponse.self, from: data)
        guard decoded.group == queueId else {
            throw URLError(.cannotParseResponse)
        }
        // Written only after decoding, so a broken response never replaces a good cache.
        if let cacheURL = cacheURL(for: queueId) {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        }
        return decoded
    }

    /// The last schedule that ``fetchResponse(for:)`` downloaded for `queueId`, if any.
    public func cachedResponse(for queueId: String) -> ScheduleResponse? {
        guard let cacheURL = cacheURL(for: queueId),
              let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode(ScheduleResponse.self, from: data),
              decoded.group == queueId
        else { return nil }
        return decoded
    }

    /// Pick today and tomorrow from `response`, where "today" is the Kyiv date of `now`.
    ///
    /// Days whose `slots` are `nil` (not yet published) are omitted rather than treated as power-on.
    public func parse(response: ScheduleResponse, now: Date = .now) -> FetchResult {
        let calendar = KyivTime.calendar

        let days: [DaySchedule] = response.days.compactMap { day in
            guard let rawSlots = day.slots, rawSlots.count == 24,
                  let midnight = Self.kyivMidnight(from: day.date)
            else { return nil }
            let slots = rawSlots.enumerated().map { HourSlot(id: $0.offset + 1, slotCode: $0.element) }
            return DaySchedule(id: Int(midnight.timeIntervalSince1970), date: midnight, slots: slots)
        }

        let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return FetchResult(
            todaySchedule: days.first { calendar.isDate($0.date, inSameDayAs: now) },
            tomorrowSchedule: days.first { calendar.isDate($0.date, inSameDayAs: tomorrowDate) },
            lastUpdated: response.lastUpdated
        )
    }

    private static func kyivMidnight(from isoDate: String) -> Date? {
        let parts = isoDate.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2])
        else { return nil }
        var components = DateComponents()
        components.calendar = KyivTime.calendar
        components.timeZone = KyivTime.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.minute = 0
        components.second = 0
        guard components.isValidDate(in: KyivTime.calendar) else { return nil }
        return KyivTime.calendar.date(from: components)
    }
}
