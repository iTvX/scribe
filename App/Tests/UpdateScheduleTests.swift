import Foundation
import Testing

@Suite struct UpdateScheduleTests {
    let temporary = TemporaryDefaults()
    var schedule: UpdateSchedule { UpdateSchedule(defaults: temporary.defaults) }

    @Test func dueOncePerDay() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(schedule.isDue(now: start))
        schedule.recordProbe(at: start)
        #expect(!schedule.isDue(now: start.addingTimeInterval(60)))
        #expect(!schedule.isDue(now: start.addingTimeInterval(UpdateSchedule.interval - 1)))
        #expect(schedule.isDue(now: start.addingTimeInterval(UpdateSchedule.interval)))
    }

    /// A clock set back must not put the next look off for days.
    @Test func dueWhenTheClockWentBack() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        schedule.recordProbe(at: start)
        #expect(schedule.isDue(now: start.addingTimeInterval(-60)))
    }
}
