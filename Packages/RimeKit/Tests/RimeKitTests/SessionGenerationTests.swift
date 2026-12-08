import Foundation
@testable import RimeKit
import Testing

/// librime's session IDs are the addresses of its sessions and come back for
/// new sessions once old ones are gone, so after a restart or a sync an old
/// ID could name another client's session. An ID from an older generation
/// must never count as a session, whatever number librime has reused.
///
/// These tests start a new generation without dropping librime's sessions,
/// so other suites' sessions stay usable; the service tests restart and sync
/// for real.
@MainActor @Suite(.serialized) struct SessionGenerationTests {
    let engine = TestEngine.engine

    @Test func anIDFromAnOlderGenerationNamesNoSession() throws {
        let old = try #require(engine.createSession())
        engine.startNewGeneration()
        let new = try #require(engine.createSession())
        defer {
            engine.destroySession(new)
            engine.destroyLibrimeSession(numbered: old.rawValue)
        }

        #expect(new.generation == old.generation + 1)
        // librime still has the old session; the old ID no longer reaches it.
        #expect(engine.librimeHasSession(numbered: old.rawValue))
        #expect(!engine.sessionExists(old))
        #expect(engine.sessionExists(new))
    }

    @Test func destroyingAnIDFromAnOlderGenerationDestroysNothing() throws {
        let old = try #require(engine.createSession())
        engine.startNewGeneration()
        defer { engine.destroyLibrimeSession(numbered: old.rawValue) }

        engine.destroySession(old)
        // Had librime given this number to another client, it would still be there.
        #expect(engine.librimeHasSession(numbered: old.rawValue))
    }

    @Test func notificationsCarryTheGenerationTheyWereSentIn() throws {
        let session = try #require(engine.createSession())
        defer { engine.destroySession(session) }
        #expect(session.generation == engine.sessionGeneration)
        #expect(session == RimeSessionID(rawValue: session.rawValue, generation: engine.sessionGeneration))
        #expect(session != RimeSessionID(rawValue: session.rawValue, generation: engine.sessionGeneration - 1))
    }
}
