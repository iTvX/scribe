import Foundation
import Testing

@MainActor
@Suite struct StrictTimerTests {
    @Test func itFiresOnceAndNotTooEarly() async throws {
        let timer = StrictTimer()
        let start = ProcessInfo.processInfo.systemUptime
        var fired: [TimeInterval] = []
        await withCheckedContinuation { done in
            timer.start(after: 0.008) {
                fired.append(ProcessInfo.processInfo.systemUptime - start)
                done.resume()
            }
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(fired.count == 1)
        #expect(try #require(fired.first) >= 0.008)
    }

    @Test func aNewStartReplacesTheOldOneAndCancelEndsIt() async throws {
        let timer = StrictTimer()
        var fired: [Int] = []
        timer.start(after: 0.001) { fired.append(1) }
        timer.start(after: 0.002) { fired.append(2) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(fired == [2])
        timer.start(after: 0.001) { fired.append(3) }
        timer.cancel()
        try await Task.sleep(for: .milliseconds(30))
        #expect(fired == [2])
    }
}
