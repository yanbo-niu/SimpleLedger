import Foundation
import Testing
@testable import SimpleLedger

@MainActor
struct DailyNotificationPlanTests {
    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private var morning: Date { date("2026-11-04T07:00:00+08:00") }

    private func enabled(hour: Int = 8, minute: Int = 0) -> DailyNotificationSettings {
        DailyNotificationSettings(isEnabled: true, hour: hour, minute: minute)
    }

    private func plan(state: DailyNotificationState? = nil,
                      settings: DailyNotificationSettings? = nil, permitted: Bool = true,
                      pending: [DailyNotificationPending] = [], delivered: Set<String> = [],
                      now: Date? = nil) throws -> DailyNotificationPlan {
        try DailyNotificationPlan.make(state: state ?? DailyNotificationState(), settings: settings ?? enabled(),
            permitted: permitted, pending: pending, deliveredIDs: delivered, now: now ?? morning)
    }

    private func pending(_ request: DailyNotificationReservation) -> DailyNotificationPending {
        DailyNotificationPending(id: request.id, fireDate: request.fireDate, isCurrentGenericRequest: true)
    }

    @Test func defaultsAreOptInAtEightSingaporeTime() throws {
        let settings = DailyNotificationSettings()
        #expect(!settings.isEnabled)
        #expect(settings.hour == 8)
        #expect(settings.minute == 0)
        let result = try plan(settings: settings)
        #expect(result.requests.isEmpty)
        #expect(result.state.settings == settings)
    }

    @Test func enabledPlanHasFortyFiveUniqueConsecutiveSingaporeDays() throws {
        let result = try plan()
        #expect(result.requests.count == 45)
        #expect(Set(result.requests.map(\.id)).count == 45)
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-04")
        #expect(result.requests.last?.id == "simpleledger.daily.2026-12-18")
        for (offset, request) in result.requests.enumerated() {
            let expected = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: offset,
                to: date("2026-11-04T08:00:00+08:00"))!
            #expect(request.fireDate == expected)
        }
    }

    @Test func beforeConfiguredMinuteNeverUsesAnImmediateOrEarlierTrigger() throws {
        let now = date("2026-11-04T07:59:59+08:00")
        let result = try plan(now: now)
        #expect(result.requests.first?.fireDate == date("2026-11-04T08:00:00+08:00"))
        #expect(result.requests.allSatisfy { $0.fireDate > now })
    }

    @Test func atOrAfterConfiguredTimeStartsTomorrowWithoutCatchUp() throws {
        for text in ["2026-11-04T08:00:00+08:00", "2026-11-04T08:00:01+08:00",
                     "2026-11-04T23:59:59+08:00"] {
            let result = try plan(now: date(text))
            #expect(result.requests.count == 45)
            #expect(result.requests.first?.fireDate == date("2026-11-05T08:00:00+08:00"))
            #expect(!result.requests.contains { $0.id == "simpleledger.daily.2026-11-04" })
        }
    }

    @Test func singaporeMidnightDeterminesDayInsteadOfUTCDate() throws {
        let result = try plan(now: date("2026-11-03T16:00:00Z"))
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-04")
        #expect(result.requests.first?.fireDate == date("2026-11-04T00:00:00Z"))
        let before = try plan(now: date("2026-11-03T15:59:59Z"))
        #expect(before.requests.first?.fireDate == result.requests.first?.fireDate)
    }

    @Test func decemberCrossesYearWithStableCalendarDayIDs() throws {
        let result = try plan(now: date("2026-12-31T09:00:00+08:00"))
        #expect(result.requests.first?.id == "simpleledger.daily.2027-01-01")
        #expect(result.requests.first?.fireDate == date("2027-01-01T08:00:00+08:00"))
        #expect(result.requests[1].id == "simpleledger.daily.2027-01-02")
    }

    @Test func leapDayExistsOnlyInLeapYear() throws {
        let leap = try plan(now: date("2024-02-28T09:00:00+08:00"))
        #expect(leap.requests[0].id == "simpleledger.daily.2024-02-29")
        #expect(leap.requests[1].id == "simpleledger.daily.2024-03-01")
        let ordinary = try plan(now: date("2025-02-28T09:00:00+08:00"))
        #expect(ordinary.requests[0].id == "simpleledger.daily.2025-03-01")
    }

    @Test func sameInstantInTravelTimeZonesProducesIdenticalPlan() throws {
        let singapore = try plan(now: date("2026-11-04T07:00:00+08:00"))
        for representation in ["2026-11-03T23:00:00Z", "2026-11-03T15:00:00-08:00",
                               "2026-11-04T12:00:00+13:00"] {
            let travel = try plan(now: date(representation))
            #expect(travel.requests == singapore.requests)
            #expect(travel.state == singapore.state)
        }
    }

    @Test func configuredMidnightAndLastMinuteUseExactSelectedMinute() throws {
        let midnight = try plan(settings: enabled(hour: 0), now: date("2026-11-04T00:00:00+08:00"))
        #expect(midnight.requests.first?.fireDate == date("2026-11-05T00:00:00+08:00"))
        let lastMinute = try plan(settings: enabled(hour: 23, minute: 59))
        #expect(lastMinute.requests.first?.fireDate == date("2026-11-04T23:59:00+08:00"))
    }

    @Test func changingTimeWithReservedTodayAlwaysSkipsToday() throws {
        let initial = try plan()
        for settings in [enabled(hour: 9, minute: 15), enabled(hour: 7, minute: 30)] {
            let changed = try plan(state: initial.state, settings: settings,
                pending: initial.requests.map { pending($0) })
            #expect(changed.state.blockedThrough == date("2026-11-04T00:00:00+08:00"))
            #expect(changed.requests.first?.id == "simpleledger.daily.2026-11-05")
            #expect(changed.removeIDs.contains("simpleledger.daily.2026-11-04"))
            let first = try #require(changed.requests.first)
            let components = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: first.fireDate)
            #expect(components.hour == settings.hour)
            #expect(components.minute == settings.minute)
        }
    }

    @Test func firstEnableWithCustomTimeCanUseAnUnreservedFutureTimeToday() throws {
        let result = try plan(settings: enabled(hour: 10, minute: 45))
        #expect(result.requests.first?.fireDate == date("2026-11-04T10:45:00+08:00"))
        #expect(result.state.settings == enabled(hour: 10, minute: 45))
    }

    @Test func disabledNotificationsRemoveOnlyOwnedRequestsAndRetainTodayEvidence() throws {
        let initial = try plan()
        let unrelated = DailyNotificationPending(id: "another.feature.2026-11-04", fireDate: morning,
                                                 isCurrentGenericRequest: false)
        let result = try plan(state: initial.state, settings: DailyNotificationSettings(),
            pending: initial.requests.map { pending($0) } + [unrelated])
        #expect(result.requests.isEmpty)
        #expect(Set(result.removeIDs) == Set(initial.requests.map(\.id)))
        #expect(result.state.reservations == [initial.requests[0]])
        #expect(result.state.blockedThrough == date("2026-11-04T00:00:00+08:00"))
    }

    @Test func deniedPermissionNeverSchedulesAndCancelsOwnedRequests() throws {
        let initial = try plan()
        let result = try plan(state: initial.state, permitted: false,
                              pending: initial.requests.map { pending($0) })
        #expect(result.requests.isEmpty)
        #expect(Set(result.removeIDs) == Set(initial.requests.map(\.id)))
        #expect(result.state.reservations == [initial.requests[0]])
        #expect(result.state.settings.isEnabled)
    }

    @Test func disablingAndReenablingCannotResurrectTheSameDaysReservation() throws {
        let initial = try plan()
        let disabled = try plan(state: initial.state, settings: DailyNotificationSettings(),
                                pending: initial.requests.map { pending($0) })
        let reenabled = try plan(state: disabled.state)
        #expect(reenabled.requests.first?.id == "simpleledger.daily.2026-11-05")
        #expect(!reenabled.requests.contains { $0.id == initial.requests[0].id })
    }

    @Test func restartWithMatchingPendingEvidencePreservesTheExactPlan() throws {
        let initial = try plan()
        // Exercise the same value boundary used when reopening persisted state.
        let reopened = try JSONDecoder().decode(DailyNotificationState.self,
            from: JSONEncoder().encode(initial.state))
        let result = try plan(state: reopened, pending: initial.requests.map { pending($0) },
                              now: date("2026-11-04T07:30:00+08:00"))
        #expect(result.requests == initial.requests)
        #expect(result.state == initial.state)
        #expect(result.removeIDs.isEmpty)
    }

    @Test func missingPendingAfterRestartConsumesTodayEvenWithoutDeliveredEvidence() throws {
        let initial = try plan()
        let remaining = initial.requests.dropFirst().map { pending($0) }
        let result = try plan(state: initial.state, pending: remaining, delivered: [])
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-05")
        #expect(result.state.blockedThrough == date("2026-11-04T00:00:00+08:00"))
        #expect(result.state.reservations.contains(initial.requests[0]))
    }

    @Test func mismatchedPendingTimeCannotProveTodaysReservationIsStillWaiting() throws {
        let initial = try plan()
        let wrong = DailyNotificationPending(id: initial.requests[0].id,
            fireDate: date("2026-11-04T09:00:00+08:00"), isCurrentGenericRequest: true)
        let result = try plan(state: initial.state, pending: [wrong])
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-05")
        #expect(result.removeIDs.contains(wrong.id))
    }

    @Test func deliveredTodayIsNeverReissuedEvenIfPendingEvidenceAlsoExists() throws {
        let initial = try plan()
        let result = try plan(state: initial.state, pending: initial.requests.map { pending($0) },
                              delivered: [initial.requests[0].id])
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-05")
        #expect(result.removeIDs.contains(initial.requests[0].id))
    }

    @Test func unknownOwnedRequestsBlockTodayAndAreRemoved() throws {
        for unknown in [
            DailyNotificationPending(id: DailyNotificationPlan.prefix + "legacy", fireDate: morning,
                                     isCurrentGenericRequest: false),
            DailyNotificationPending(id: DailyNotificationPlan.prefix + "2026-11-04", fireDate: nil,
                                     isCurrentGenericRequest: true)
        ] {
            let result = try plan(pending: [unknown])
            #expect(result.requests.first?.id == "simpleledger.daily.2026-11-05")
            #expect(result.removeIDs == [unknown.id])
        }
    }

    @Test func orphanedTodayRequestCannotAuthorizeAnotherReportAfterItsTime() throws {
        let orphan = DailyNotificationPending(id: "simpleledger.daily.2026-11-04",
            fireDate: date("2026-11-04T08:00:00+08:00"), isCurrentGenericRequest: true)
        // The original reservation was lost. A pending row alone cannot prove
        // that a report was not delivered or that changing time is safe today.
        let result = try plan(settings: enabled(hour: 9), pending: [orphan],
                              now: date("2026-11-04T08:30:00+08:00"))
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-05")
        #expect(result.removeIDs == [orphan.id])
    }

    @Test func passingAReservedFireTimeAdvancesFenceWithoutNeedingDeliveryHistory() throws {
        let initial = try plan()
        let result = try plan(state: initial.state, pending: initial.requests.map { pending($0) },
                              delivered: [], now: date("2026-11-05T08:00:00+08:00"))
        #expect(result.state.blockedThrough == date("2026-11-05T00:00:00+08:00"))
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-06")
        #expect(result.requests.allSatisfy { $0.fireDate > date("2026-11-05T08:00:00+08:00") })
    }

    @Test func clockRollbackNeverReopensDaysAtOrBelowPersistedFence() throws {
        var state = DailyNotificationState()
        state.settings = enabled()
        state.blockedThrough = date("2026-11-07T00:00:00+08:00")
        let result = try plan(state: state)
        #expect(result.state.blockedThrough == state.blockedThrough)
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-08")
        #expect(result.requests.allSatisfy { $0.fireDate > date("2026-11-08T00:00:00+08:00") })
        let repeated = try plan(state: result.state, pending: result.requests.map { pending($0) },
                                now: date("2026-11-02T07:00:00+08:00"))
        #expect(repeated.state.blockedThrough == state.blockedThrough)
        #expect(repeated.requests.first?.id == "simpleledger.daily.2026-11-08")
    }

    /// Fallback text, used only when yesterday's records cannot be read.
    @Test func genericContentHasNoCachedAmountsCountsOrSpecificHistoricalDate() {
        let content = DailyNotificationPlan.title + DailyNotificationPlan.body
        #expect(DailyNotificationPlan.title == "昨日支出")
        #expect(content.contains("待处理记录"))
        #expect(!content.contains("SGD"))
        #expect(!content.contains("S$"))
        #expect(!content.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) })
    }

    @Test func unrelatedNotificationsAreNeitherRemovedNorUsedAsDailyDeliveryEvidence() throws {
        let unrelated = DailyNotificationPending(id: "other.daily.2026-11-04", fireDate: nil,
                                                 isCurrentGenericRequest: false)
        let result = try plan(pending: [unrelated], delivered: [unrelated.id])
        #expect(result.requests.first?.id == "simpleledger.daily.2026-11-04")
        #expect(result.removeIDs.isEmpty)
    }

    @Test func invalidClockConfigurationAndUnsupportedStateVersionAreRejected() {
        for settings in [enabled(hour: -1), enabled(hour: 24), enabled(minute: -1), enabled(minute: 60)] {
            #expect(throws: DailyNotificationError.self) { try plan(settings: settings) }
        }
        var future = DailyNotificationState()
        future.version = 2
        #expect(throws: DailyNotificationError.self) { try plan(state: future) }
        #expect(throws: DailyNotificationError.self) { try plan(now: Date(timeIntervalSinceReferenceDate: .nan)) }
        #expect(throws: DailyNotificationError.self) { try plan(now: date("0001-01-01T00:00:00Z")) }
    }
}
