import Foundation
import Testing
@testable import SherwaniManor

/// Which way the app reaches Home Assistant: the home network first, the internet as the backup.
@Suite("Choosing a route")
struct RouteRaceTests {
    // MARK: On a local network, with a remote address saved

    @Test func homeGetsAHeadStartOnALocalNetwork() {
        let race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.startNow == [.home])
        #expect(race.wait == RouteRace.headStart)
    }

    @Test func homeAnswers() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.signedIn(.home)) == .use(.home))
        // The head start ending afterwards must not open the internet route as well.
        #expect(race.handle(.headStartOver) == .none)
    }

    @Test func homeTimesOutAndTheInternetAnswers() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.headStartOver) == .start(.internet))
        #expect(race.handle(.signedIn(.internet)) == .use(.internet))
        // The home address giving up later changes nothing.
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .none)
    }

    @Test func homeStillWinsIfItAnswersAfterTheHeadStart() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.headStartOver) == .start(.internet))
        #expect(race.handle(.signedIn(.home)) == .use(.home))
        #expect(race.handle(.signedIn(.internet)) == .none)
    }

    @Test func aQuickFailureAtHomeDoesNotWaitOutTheHeadStart() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .start(.internet))
        #expect(race.handle(.headStartOver) == .none)
        #expect(race.handle(.signedIn(.internet)) == .use(.internet))
    }

    @Test func neitherAnswers() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.headStartOver) == .start(.internet))
        #expect(race.handle(.failed(.internet, tokenRefused: false)) == .none)   // home is still trying
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .giveUp(tokenRefused: false))
    }

    // MARK: Off a local network

    @Test func bothStartTogetherOffALocalNetwork() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: false)
        #expect(race.startNow == [.home, .internet])
        #expect(race.wait == nil)
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .none)
        #expect(race.handle(.signedIn(.internet)) == .use(.internet))
    }

    // MARK: No remote address saved

    @Test("With no remote address the app behaves as before", arguments: [true, false])
    func noRemoteAddress(isOnLocalNetwork: Bool) {
        var race = RouteRace(hasRemote: false, isOnLocalNetwork: isOnLocalNetwork)
        #expect(race.startNow == [.home])
        #expect(race.wait == nil)
        #expect(race.handle(.headStartOver) == .none)
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .giveUp(tokenRefused: false))
    }

    @Test func noRemoteAddressAndHomeAnswers() {
        var race = RouteRace(hasRemote: false, isOnLocalNetwork: true)
        #expect(race.handle(.signedIn(.home)) == .use(.home))
    }

    // MARK: A refused token

    @Test func aRefusalAtHomeCountsWhenItIsTheOnlyAddress() {
        var race = RouteRace(hasRemote: false, isOnLocalNetwork: true)
        #expect(race.handle(.failed(.home, tokenRefused: true)) == .giveUp(tokenRefused: true))
    }

    /// On someone else's network, whatever answers at the home address is not this house.
    @Test func aRefusalAtHomeAloneDoesNotCostTheToken() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(race.handle(.failed(.home, tokenRefused: true)) == .start(.internet))
        #expect(race.handle(.signedIn(.internet)) == .use(.internet))

        var offline = RouteRace(hasRemote: true, isOnLocalNetwork: true)
        #expect(offline.handle(.failed(.home, tokenRefused: true)) == .start(.internet))
        #expect(offline.handle(.failed(.internet, tokenRefused: false)) == .giveUp(tokenRefused: false))
    }

    @Test func aRefusalOverTheInternetCounts() {
        var race = RouteRace(hasRemote: true, isOnLocalNetwork: false)
        #expect(race.handle(.failed(.home, tokenRefused: false)) == .none)
        #expect(race.handle(.failed(.internet, tokenRefused: true)) == .giveUp(tokenRefused: true))
    }

    // MARK: Back to the home network

    @Test func looksForHomeAfterANetworkChange() {
        // Over the internet and now on Wi-Fi: this may be the home network again.
        #expect(RouteRace.shouldLookForHome(using: .internet, isOnLocalNetwork: true))
        // Still on cellular, already at home, or not connected at all: nothing to look for.
        #expect(!RouteRace.shouldLookForHome(using: .internet, isOnLocalNetwork: false))
        #expect(!RouteRace.shouldLookForHome(using: .home, isOnLocalNetwork: true))
        #expect(!RouteRace.shouldLookForHome(using: nil, isOnLocalNetwork: true))
    }

    // MARK: Addresses typed into Settings

    @Test func addressesAsTyped() {
        #expect(HomeAssistantSettingsView.address("  homeassistant.local:8123\n", defaultScheme: "http")?.absoluteString
                == "http://homeassistant.local:8123")
        #expect(HomeAssistantSettingsView.address("example.ui.nabu.casa", defaultScheme: "https")?.absoluteString
                == "https://example.ui.nabu.casa")
        #expect(HomeAssistantSettingsView.address("https://example.ui.nabu.casa", defaultScheme: "http")?.scheme == "https")
        #expect(HomeAssistantSettingsView.address("   ", defaultScheme: "https") == nil)
    }
}
