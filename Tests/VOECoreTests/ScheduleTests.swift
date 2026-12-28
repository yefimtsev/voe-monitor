import Foundation
import Testing
@testable import VOECore

/// Fixture: queue 2.1 on 2026-12-28 (Kyiv), off 12:00–14:00 and 18:00–20:00.
/// 2026-12-29 is published all-on; 2026-12-30 is unpublished (`slots: null`).
private let response21: ScheduleResponse = loadFixture("schedule-2.1")

/// Fixture: queue 3.1 on 2026-12-28 (Kyiv), off 08:00–10:00 and 20:00–22:30 (`2` at slot 23).
/// 2026-12-29 is unpublished (`slots: null`).
private let response31: ScheduleResponse = loadFixture("schedule-3.1")

private func loadFixture(_ name: String) -> ScheduleResponse {
    let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json")!
    return try! JSONDecoder().decode(ScheduleResponse.self, from: Data(contentsOf: url))
}

/// Kyiv midnight of 2026-12-28 (UTC+2).
private let todayMidnight = Date(timeIntervalSince1970: 1_798_408_800)

private func kyiv(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
    todayMidnight.addingTimeInterval(TimeInterval(dayOffset * 86_400 + hour * 3_600 + minute * 60))
}

private func timeline(_ response: ScheduleResponse, at now: Date) -> OutageTimeline {
    ScheduleFetcher().parse(response: response, now: now).timeline
}

private let enLocale = Locale(identifier: "en")

@Suite struct ParsingTests {
    @Test func picksTodayAndTomorrowByKyivDate() {
        let result = ScheduleFetcher().parse(response: response21, now: kyiv(12))
        #expect(result.todaySchedule?.id == 1_798_408_800)
        #expect(result.tomorrowSchedule?.id == 1_798_495_200)
        #expect(result.todaySchedule?.slots.count == 24)
    }

    @Test func omitsUnpublishedDaysWithNullSlots() {
        let result = ScheduleFetcher().parse(response: response31, now: kyiv(12))
        #expect(result.todaySchedule?.id == 1_798_408_800)
        #expect(result.tomorrowSchedule == nil)
    }

    @Test(arguments: [
        ("2026-12-28T00:00:00+02:00", 0.0),
        ("2026-12-27T22:00:00.335Z", 0.335),
        ("2026-12-27T22:00:00Z", 0.0),
    ])
    func readsISO8601UpdateTimes(timestamp: String, fractionalSeconds: TimeInterval) throws {
        let slots = Array(repeating: 0, count: 7) + [1] + Array(repeating: 0, count: 16)
        let json = """
            {
              "group": "2.1",
              "updated_at": "\(timestamp)",
              "days": [{ "date": "2026-12-28", "slots": \(slots) }]
            }
            """
        let response = try JSONDecoder().decode(ScheduleResponse.self, from: Data(json.utf8))
        let result = ScheduleFetcher().parse(response: response, now: kyiv(7, 30))

        #expect(result.timeline.status(at: kyiv(7, 30)) == .off)
        #expect(result.lastUpdated == todayMidnight.addingTimeInterval(fractionalSeconds))
    }

    @Test func cachedFileAfterMidnightShiftsToday() {
        let result = ScheduleFetcher().parse(response: response21, now: kyiv(0, 30, dayOffset: 1))
        #expect(result.todaySchedule?.id == 1_798_495_200)
        #expect(result.tomorrowSchedule == nil)
    }

    @Test(arguments: ["", "9.9", "../2.1", "2.1/extra"])
    func rejectsUnknownQueueForURLAndCache(queueId: String) {
        let fetcher = ScheduleFetcher(cacheDirectory: FileManager.default.temporaryDirectory)
        #expect(ScheduleFetcher.dataURL(for: queueId) == nil)
        #expect(fetcher.cacheURL(for: queueId) == nil)
        #expect(fetcher.cachedResponse(for: queueId) == nil)
    }

    @Test func buildsSvitlobotURLForValidQueue() {
        #expect(
            ScheduleFetcher.dataURL(for: "2.1")?.absoluteString
                == "https://raw.githubusercontent.com/Svitlobot-official/timetables/main/vinnytsia/2.1.json"
        )
    }

    @Test(arguments: [
        (0, PowerStatus.on, PowerStatus.on),
        (1, .off, .off),
        (2, .off, .on),
        (3, .on, .off),
        (99, .unknown, .unknown),
    ])
    func slotCodeMapsToHalves(code: Int, first: PowerStatus, second: PowerStatus) {
        let slot = HourSlot(id: 1, slotCode: code)
        #expect(slot.firstHalf == first)
        #expect(slot.secondHalf == second)
    }

    @Test func halfHourSlotSummarisesAsPartial() {
        let slot = ScheduleFetcher().parse(response: response31, now: kyiv(12)).todaySchedule?.slots[22]
        #expect(slot?.status == .partial)
    }

    @Test func cacheRoundTripsPerQueueAndRejectsMismatchedGroup() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "voe-\(UUID().uuidString)")
        let fetcher = ScheduleFetcher(cacheDirectory: dir)
        #expect(fetcher.cachedResponse(for: "2.1") == nil)

        let fixture = Bundle.module.url(forResource: "Fixtures/schedule-2.1", withExtension: "json")!
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: fetcher.cacheURL(for: "2.1")!)
        #expect(fetcher.cachedResponse(for: "2.1")?.group == "2.1")
        #expect(fetcher.cachedResponse(for: "2.1")?.lastUpdated == kyiv(11, 17).addingTimeInterval(25))

        // A file with group "2.1" stored under queue "3.1" must not be trusted.
        try FileManager.default.copyItem(at: fixture, to: fetcher.cacheURL(for: "3.1")!)
        #expect(fetcher.cachedResponse(for: "3.1") == nil)
    }
}

@Suite struct TimelineTests {
    @Test func mergesNeighbouringHalves() {
        let off = timeline(response21, at: kyiv(12)).periods.filter { $0.status == .off }
        #expect(off.map(\.start) == [kyiv(12), kyiv(18)])
        #expect(off.map(\.end) == [kyiv(14), kyiv(20)])
    }

    @Test func todayAndTomorrowJoinIntoOnePeriodAcrossMidnight() {
        let last = timeline(response21, at: kyiv(12)).periods.last
        #expect(last?.start == kyiv(20))
        #expect(last?.end == kyiv(0, dayOffset: 2))
    }

    @Test func statusFollowsTheHalfHour() {
        let tl = timeline(response31, at: kyiv(12))
        #expect(tl.status(at: kyiv(22, 15)) == .off)
        #expect(tl.status(at: kyiv(22, 30)) == .on)
    }

    @Test func outsideTheScheduleIsUnknown() {
        #expect(timeline(response21, at: kyiv(12)).status(at: kyiv(1, dayOffset: 3)) == .unknown)
    }

    @Test func refreshDatesHitEveryHourAndHalfHourChangeOnce() {
        let dates = timeline(response31, at: kyiv(6, 10)).refreshDates(from: kyiv(6, 10), until: kyiv(6, 10, dayOffset: 1))
        #expect(dates.first == kyiv(6, 10))
        #expect(dates == dates.sorted())
        #expect(Set(dates).count == dates.count)
        #expect(dates.filter { $0 == kyiv(8) }.count == 1)
        #expect(dates.contains(kyiv(22, 30)))
        #expect(dates.contains(kyiv(6, dayOffset: 1)))
        #expect(dates.last! < kyiv(6, 10, dayOffset: 1))
    }

    @Test func nextFindsTheNextPeriodWithStatus() {
        let tl = timeline(response21, at: kyiv(12))
        #expect(tl.next(.on, after: kyiv(12, 30))?.start == kyiv(14))
        #expect(tl.next(.off, after: kyiv(12, 30))?.start == kyiv(18))
        #expect(tl.next(.off, after: kyiv(20)) == nil)
    }
}

@Suite struct TextTests {
    @Test func formatsKyivTime() {
        #expect(KyivTime.format(kyiv(14, 5), use24h: true) == "14:05")
        #expect(KyivTime.format(kyiv(14, 5), use24h: false) == "2:05 PM")
        #expect(KyivTime.format(kyiv(0, 30), use24h: false) == "12:30 AM")
    }

    @Test func countdownRoundsDownToMinutes() {
        #expect(ScheduleText.countdown(from: kyiv(11, 10), to: kyiv(12), locale: enLocale).contains("50"))
        let thirtySecondsBefore = kyiv(12).addingTimeInterval(-30)
        #expect(ScheduleText.countdown(from: thirtySecondsBefore, to: kyiv(12), locale: enLocale)
            == String(localized: "countdown.less_than_minute", locale: enLocale))
    }

    @Test func nextEventWhileOnPointsAtTheOutage() {
        let text = ScheduleText.nextEvent(timeline: timeline(response21, at: kyiv(11)), now: kyiv(11, 10), use24h: true, locale: enLocale)
        #expect(text.contains("12:00"))
    }

    @Test func nextEventWhileOffPointsAtRestoration() {
        let text = ScheduleText.nextEvent(timeline: timeline(response31, at: kyiv(22)), now: kyiv(22, 10), use24h: true, locale: enLocale)
        #expect(text.contains("22:30"))
    }

    @Test func noOutagesLeftIsNotEmpty() {
        let text = ScheduleText.nextEvent(timeline: timeline(response21, at: kyiv(21)), now: kyiv(21), use24h: true, locale: enLocale)
        #expect(!text.isEmpty)
        #expect(!text.contains(":"))
    }
}

@Suite struct NotificationPlanTests {
    private func config(warning: Bool = true, minutes: Int = 30) -> AppConfig {
        AppConfig(selectedQueue: "2.1", use24HourTime: true, notificationsEnabled: true, upcomingOutageWarning: warning, warningMinutes: minutes)
    }

    @Test func plansOffOnAndWarnings() {
        let plan = NotificationScheduler.plan(timeline: timeline(response21, at: kyiv(11)), config: config(), now: kyiv(11))
        #expect(plan == [
            PlannedNotification(date: kyiv(11, 30), kind: .warning(outageStart: kyiv(12))),
            PlannedNotification(date: kyiv(12), kind: .powerOff(until: kyiv(14))),
            PlannedNotification(date: kyiv(14), kind: .powerOn),
            PlannedNotification(date: kyiv(17, 30), kind: .warning(outageStart: kyiv(18))),
            PlannedNotification(date: kyiv(18), kind: .powerOff(until: kyiv(20))),
            PlannedNotification(date: kyiv(20), kind: .powerOn),
        ])
    }

    @Test func skipsWarningsAlreadyInThePast() {
        let plan = NotificationScheduler.plan(timeline: timeline(response21, at: kyiv(11, 45)), config: config(), now: kyiv(11, 45))
        #expect(plan.first == PlannedNotification(date: kyiv(12), kind: .powerOff(until: kyiv(14))))
    }

    @Test func noWarningsWhenTurnedOff() {
        let plan = NotificationScheduler.plan(timeline: timeline(response21, at: kyiv(11)), config: config(warning: false), now: kyiv(11))
        #expect(!plan.contains { if case .warning = $0.kind { true } else { false } })
    }

    @Test func nothingWhenNotificationsDisabled() {
        var disabled = config()
        disabled.notificationsEnabled = false
        #expect(NotificationScheduler.plan(timeline: timeline(response21, at: kyiv(11)), config: disabled, now: kyiv(11)).isEmpty)
    }

    @Test func halfHourOutageGetsItsOwnPair() {
        let plan = NotificationScheduler.plan(timeline: timeline(response31, at: kyiv(19)), config: config(warning: false), now: kyiv(19))
        #expect(plan == [
            PlannedNotification(date: kyiv(20), kind: .powerOff(until: kyiv(22, 30))),
            PlannedNotification(date: kyiv(22, 30), kind: .powerOn),
        ])
    }
}
