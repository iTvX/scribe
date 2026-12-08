import Foundation
import RimeKit
import Testing

/// librime's session IDs are the addresses of its sessions and come back for
/// new sessions. An ID from before a restart or a sync must never name a
/// session again, or a client that has not typed since would take over, and
/// later destroy, another client's session.
@MainActor @Suite(.serialized) struct SessionGenerationTests {
    private var configuration: RimeConfiguration {
        RimeConfiguration(
            sharedDataDirectory: TestEngine.fixtures,
            userDataDirectory: TestEngine.userDirectory,
            logDirectory: TestEngine.logDirectory,
            minimumLogLevel: 1,
            appName: TestEngine.appName
        )
    }

    @Test func anIDFromBeforeARestartNamesNoSession() throws {
        let engine = TestEngine.engine
        // Several, so that the new session is likely to reuse one's address.
        let old = try (0..<4).map { _ in try #require(engine.createSession()) }
        engine.stop()
        engine.start(configuration)
        let new = try #require(engine.createSession())
        defer { engine.destroySession(new) }

        for id in old {
            #expect(!engine.sessionExists(id))
            // Closing the old client's session must not close the new one.
            engine.destroySession(id)
        }
        #expect(engine.sessionExists(new))
        #expect(new.generation > old[0].generation)
    }

    @Test func anIDFromBeforeASyncNamesNoSession() throws {
        let engine = TestEngine.engine
        let old = try #require(engine.createSession())
        _ = engine.syncUserData()
        engine.joinMaintenance()
        let new = try #require(engine.createSession())
        defer { engine.destroySession(new) }

        #expect(!engine.sessionExists(old))
        engine.destroySession(old)
        #expect(engine.sessionExists(new))
    }

    @Test func idsKeepWorkingWithinAGeneration() throws {
        let engine = TestEngine.engine
        let id = try #require(engine.createSession())
        #expect(engine.sessionExists(id))
        #expect(id.generation == engine.sessionGeneration)
        engine.destroySession(id)
        #expect(!engine.sessionExists(id))
    }
}
