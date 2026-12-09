import Foundation
import Testing

@Suite struct UpdateScheduleTests {
    private func schedule() throws -> UpdateSchedule {
        let suite = "scribe.update-schedule.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return UpdateSchedule(defaults: defaults)
    }

    @Test func dueOncePerDay() throws {
        let schedule = try schedule()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(schedule.isDue(now: start))
        schedule.recordProbe(at: start)
        #expect(!schedule.isDue(now: start.addingTimeInterval(60)))
        #expect(!schedule.isDue(now: start.addingTimeInterval(UpdateSchedule.interval - 1)))
        #expect(schedule.isDue(now: start.addingTimeInterval(UpdateSchedule.interval)))
    }

    /// A clock set back must not put the next look off for days.
    @Test func dueWhenTheClockWentBack() throws {
        let schedule = try schedule()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        schedule.recordProbe(at: start)
        #expect(schedule.isDue(now: start.addingTimeInterval(-60)))
    }
}
