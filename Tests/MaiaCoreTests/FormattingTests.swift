import Foundation
import Testing
@testable import MaiaCore

struct FormattingTests {
    @Test func shouldDescribeCronWhenScheduleIsCommon() {
        #expect(Schedule.describe("30 7 * * *") == "Every day at 07:30")
        #expect(Schedule.describe("0 9 * * 1-5") == "Weekdays at 09:00")
        #expect(Schedule.describe("0 18 * * 7") == "Sundays at 18:00")
    }

    @Test func shouldReturnRawCronWhenScheduleIsUnusual() {
        #expect(Schedule.describe("*/15 * * * *") == "*/15 * * * *")
        #expect(Schedule.describe(nil) == "No schedule")
    }

    @Test func shouldDescribePastTimeWhenRecent() {
        // Arrange
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fiveMinutesAgo = now.addingTimeInterval(-300).formatted(.iso8601)
        // Act / Assert
        #expect(RelativeDate.past(fiveMinutesAgo, now: now) == "5 min ago")
        #expect(RelativeDate.past(now.formatted(.iso8601), now: now) == "Just now")
    }

    @Test func shouldParseTimestampWhenItHasFractionalSeconds() {
        #expect(RelativeDate.parse("2026-11-18T01:30:00.123Z") != nil)
        #expect(RelativeDate.parse("2026-11-18T01:30:00Z") != nil)
        #expect(RelativeDate.parse("yesterday") == nil)
    }

    @Test func shouldDescribeFutureTimeWhenSoon() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(RelativeDate.ahead(now.addingTimeInterval(12 * 60 + 5).formatted(.iso8601), now: now) == "in 12 min")
    }
}
