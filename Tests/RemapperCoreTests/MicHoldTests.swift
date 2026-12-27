import Testing
@testable import RemapperCore

struct MicHoldTests {
    @Test func talkRestsMutedAndMuteRestores() {
        var hold = MicHold()
        #expect(hold.down(.mute, holder: "a", currentlyMuted: false, now: 0) == true)
        #expect(hold.up(holder: "a") == false)
        #expect(hold.down(.talk, holder: "b", currentlyMuted: true, now: 0) == false)
        #expect(hold.down(.mute, holder: "a", currentlyMuted: false, now: 0) == true)
        #expect(hold.up(holder: "a") == false)
        #expect(hold.up(holder: "b") == true)
        #expect(hold.up(holder: "b") == nil)
    }

    @Test func aLostReleaseEndsMuted() {
        var hold = MicHold()
        #expect(hold.abort() == nil)
        _ = hold.down(.mute, holder: "a", currentlyMuted: false, now: 0)
        #expect(hold.abort() == true)
        #expect(hold.up(holder: "a") == nil)
        var talk = MicHold()
        _ = talk.down(.talk, holder: "b", currentlyMuted: false, now: 10)
        #expect(talk.tick(now: 10 + MicHold.maxHoldSeconds) == nil)
        #expect(talk.tick(now: 11 + MicHold.maxHoldSeconds) == true)
    }
}
