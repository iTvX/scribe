import Foundation
import ScribeConfig
import Testing

/// Uses its own defaults, never the app's.
@Suite struct DistributionIdentityTests {
    let temporary = TemporaryDefaults()
    var defaults: UserDefaults { temporary.defaults }

    @Test func scribeUntilSomethingIsStored() {
        #expect(DistributionIdentity.stored(in: defaults) == .scribe)
    }

    @Test func storingRoundTrips() {
        let squirrel = DistributionIdentity(ScribeCompatibility(reportsAsSquirrel: true))
        #expect(squirrel == DistributionIdentity(name: "鼠鬚管", codeName: "Squirrel"))
        squirrel.store(in: defaults)
        #expect(DistributionIdentity.stored(in: defaults) == squirrel)
        DistributionIdentity.scribe.store(in: defaults)
        #expect(DistributionIdentity.stored(in: defaults) == .scribe)
    }

    @Test func aDamagedRecordFallsBackToScribe() {
        defaults.set("", forKey: "distributionCodeName")
        defaults.set(42, forKey: "distributionName")
        #expect(DistributionIdentity.stored(in: defaults) == .scribe)
    }
}
