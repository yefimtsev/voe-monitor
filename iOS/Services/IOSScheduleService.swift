import Foundation
import Observation
import WidgetKit

/// Schedule service for iOS. Fetches the selected queue's schedule and shares its cache with the widget.
///
/// Status is not stored: views derive it from ``timeline`` at the time they render.
@MainActor
@Observable
final class IOSScheduleService {
    private(set) var todaySchedule: DaySchedule?
    private(set) var tomorrowSchedule: DaySchedule?
    private(set) var timeline = OutageTimeline(days: [])
    private(set) var lastError: String?
    private(set) var isLoading = false
    private(set) var lastUpdated: Date?

    var config: AppConfig {
        didSet {
            configManager.save(config)
            let queueChanged = oldValue.selectedQueue != config.selectedQueue
            if queueChanged {
                response = fetcher.cachedResponse(for: config.selectedQueue)
            }
            apply()
            WidgetCenter.shared.reloadAllTimelines()
            if queueChanged {
                Task { await fetch() }
            }
            Task { await NotificationScheduler.reschedule(timeline: timeline, config: config) }
        }
    }

    /// Minimum interval between fetches triggered by returning to the app.
    private static let staleness: TimeInterval = 120

    private let fetcher = ScheduleFetcher()
    private let configManager = SharedConfigManager()
    private var response: ScheduleResponse?
    private var inFlightQueue: String?
    private var lastFetchedAt: Date?

    init() {
        config = configManager.load()
        response = fetcher.cachedResponse(for: config.selectedQueue)
        apply()
        Task { await fetch() }
    }

    func fetchIfStale() async {
        if let lastFetchedAt, Date().timeIntervalSince(lastFetchedAt) < Self.staleness { return }
        await fetch()
    }

    func fetch() async {
        let requestedQueue = config.selectedQueue
        guard !requestedQueue.isEmpty else { return }
        guard !(isLoading && inFlightQueue == requestedQueue) else { return }

        isLoading = true
        inFlightQueue = requestedQueue
        defer {
            if inFlightQueue == requestedQueue {
                isLoading = false
                inFlightQueue = nil
            }
        }
        lastError = nil
        lastFetchedAt = Date()

        do {
            let fetched = try await fetcher.fetchResponse(for: requestedQueue)
            guard config.selectedQueue == requestedQueue else { return }
            response = fetched
            apply()
            WidgetCenter.shared.reloadAllTimelines()
            await NotificationScheduler.reschedule(timeline: timeline, config: config)
        } catch {
            guard config.selectedQueue == requestedQueue else { return }
            lastError = error.localizedDescription
        }
    }

    /// Re-parse for the current queue and day.
    func apply(now: Date = .now) {
        guard let response, response.group == config.selectedQueue else {
            todaySchedule = nil
            tomorrowSchedule = nil
            lastUpdated = nil
            timeline = OutageTimeline(days: [])
            return
        }
        let result = fetcher.parse(response: response, now: now)
        todaySchedule = result.todaySchedule
        tomorrowSchedule = result.tomorrowSchedule
        lastUpdated = result.lastUpdated
        timeline = result.timeline
    }
}
