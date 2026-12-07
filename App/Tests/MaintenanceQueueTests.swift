import Testing

@MainActor
final class FakeMaintenanceEngine: MaintenanceEngine {
    var isInMaintenance = false
    var log: [String] = []

    func reload() {
        log.append("reload")
        isInMaintenance = true
    }

    func reloadFrontend() {
        log.append("frontend")
    }

    func startSync() -> Bool {
        log.append("sync")
        isInMaintenance = true
        return true
    }
}

@MainActor
@Suite struct MaintenanceQueueTests {
    let engine = FakeMaintenanceEngine()
    let queue: MaintenanceQueue

    init() {
        queue = MaintenanceQueue(engine: engine)
    }

    @Test func runsAtOnceWhenIdle() {
        queue.enqueue(.sync)
        #expect(engine.log == ["sync"])
        #expect(queue.pending.isEmpty)
    }

    @Test func syncRightAfterReloadWaitsForTheDeploy() {
        queue.enqueue(.reload)
        queue.enqueue(.sync)
        #expect(engine.log == ["reload"])
        #expect(queue.pending == [.sync])

        queue.resume()  // still deploying
        #expect(engine.log == ["reload"])

        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["reload", "sync"])
        #expect(queue.pending.isEmpty)
    }

    @Test func waitsForMaintenanceAlreadyRunning() {
        engine.isInMaintenance = true  // as during the deploy at launch
        queue.enqueue(.reload)
        #expect(engine.log.isEmpty)
        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["reload"])
    }

    @Test func repeatedRequestsAreCoalesced() {
        engine.isInMaintenance = true
        queue.enqueue(.reload)
        queue.enqueue(.sync)
        queue.enqueue(.reload)
        queue.enqueue(.sync)
        #expect(queue.pending == [.reload, .sync])
    }

    @Test func aFrontendReloadFinishesAtOnceAndTheNextTaskStarts() {
        engine.isInMaintenance = true
        queue.enqueue(.reloadFrontend)
        queue.enqueue(.sync)
        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["frontend", "sync"])
        #expect(queue.pending.isEmpty)
    }

    @Test func aReloadCoversAFrontendReload() {
        engine.isInMaintenance = true
        queue.enqueue(.reloadFrontend)
        queue.enqueue(.sync)
        queue.enqueue(.reload)
        #expect(queue.pending == [.sync, .reload])
        queue.enqueue(.reloadFrontend)
        #expect(queue.pending == [.sync, .reload])
    }

    @Test func aFrontendReloadAfterASyncWaitsForIt() {
        queue.enqueue(.sync)
        queue.enqueue(.reloadFrontend)
        #expect(engine.log == ["sync"])
        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["sync", "frontend"])
    }

    @Test func runsOneTaskAtATime() {
        engine.isInMaintenance = true
        queue.enqueue(.reload)
        queue.enqueue(.sync)
        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["reload"])
        #expect(queue.pending == [.sync])
        engine.isInMaintenance = false
        queue.resume()
        #expect(engine.log == ["reload", "sync"])
    }
}
