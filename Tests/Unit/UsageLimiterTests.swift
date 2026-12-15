import Testing
import Foundation
@testable import ReviewReply

struct UsageLimiterTests {
    @Test func freshUserCanGenerate() {
        let l = UsageLimiter(defaults: makeDefaults(), calendar: calendar("UTC"))
        #expect(l.canGenerate(isPro: false, now: date("2026-03-01T10:00:00Z")))
    }

    @Test func successUsesTheDay_nextDayResets() {
        let l = UsageLimiter(defaults: makeDefaults(), calendar: calendar("UTC"))
        l.recordSuccess(now: date("2026-03-01T10:00:00Z"))
        #expect(!l.canGenerate(isPro: false, now: date("2026-03-01T23:59:00Z")))
        #expect(l.canGenerate(isPro: false, now: date("2026-03-02T00:01:00Z")))
    }

    @Test func proBypasses() {
        let l = UsageLimiter(defaults: makeDefaults(), calendar: calendar("UTC"))
        l.recordSuccess(now: date("2026-03-01T10:00:00Z"))
        #expect(l.canGenerate(isPro: true, now: date("2026-03-01T11:00:00Z")))
    }

    @Test func noRecordMeansNoUse() {
        let l = UsageLimiter(defaults: makeDefaults(), calendar: calendar("UTC"))
        #expect(l.canGenerate(isPro: false, now: date("2026-03-01T10:00:00Z")))
        #expect(l.canGenerate(isPro: false, now: date("2026-03-01T10:00:01Z")))
    }

    @Test func dayFollowsTheCalendarTimeZone() {
        let defaults = makeDefaults()
        let now = date("2026-03-01T23:30:00Z") // Mar 1 in UTC, Mar 2 in Istanbul
        UsageLimiter(defaults: defaults, calendar: calendar("UTC")).recordSuccess(now: now)
        // Same instant, different zone: it is a different calendar day there.
        #expect(UsageLimiter(defaults: defaults, calendar: calendar("Europe/Istanbul")).canGenerate(isPro: false, now: now))
        #expect(!UsageLimiter(defaults: defaults, calendar: calendar("UTC")).canGenerate(isPro: false, now: now))
    }
}
