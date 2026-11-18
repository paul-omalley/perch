import Foundation
import Testing
@testable import RemapperCore

/// The stable string the audio stash stores for each key.
struct AudioStashCodingTests {
    @Test func encodesUidThenScope() {
        #expect(AudioStashCoding.string(for: AudioKey(uid: "abc", scope: .output)) == "abc|output")
        #expect(AudioStashCoding.string(for: AudioKey(uid: "abc", scope: .input)) == "abc|input")
    }

    @Test func roundTripsBothScopes() {
        for scope in [AudioScope.output, .input] {
            let key = AudioKey(uid: "BuiltInSpeakerDevice", scope: scope)
            #expect(AudioStashCoding.key(from: AudioStashCoding.string(for: key)) == key)
        }
    }

    @Test func aUidContainingTheSeparatorStillRoundTrips() {
        let key = AudioKey(uid: "AppleUSBAudioEngine:Vendor|Model:1|2", scope: .input)
        #expect(AudioStashCoding.key(from: AudioStashCoding.string(for: key)) == key)
    }

    @Test func rejectsMalformedStrings() {
        #expect(AudioStashCoding.key(from: "") == nil)
        #expect(AudioStashCoding.key(from: "nobar") == nil)
        #expect(AudioStashCoding.key(from: "|output") == nil)
        #expect(AudioStashCoding.key(from: "uid|") == nil)
        #expect(AudioStashCoding.key(from: "uid|both") == nil)
        #expect(AudioStashCoding.key(from: "uid|Output") == nil)
    }
}
