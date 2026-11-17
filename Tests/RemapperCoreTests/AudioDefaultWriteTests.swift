import Foundation
import Testing
@testable import RemapperCore

/// Which system properties a default switch writes, and which write decides whether it worked.
struct AudioDefaultWriteTests {
    @Test func inputWritesOnlyTheDefaultInput() {
        #expect(AudioDefaultWrite.plan(scope: .input, canBeSystemDefault: true) == [.defaultInput])
        #expect(AudioDefaultWrite.plan(scope: .input, canBeSystemDefault: nil) == [.defaultInput])
    }

    @Test func outputAlsoMovesTheSystemOutputWhenTheDeviceCanTakeIt() {
        #expect(AudioDefaultWrite.plan(scope: .output, canBeSystemDefault: true) == [.defaultOutput, .systemOutput])
    }

    @Test func aMissingCanBeSystemDefaultPropertyCountsAsYes() {
        #expect(AudioDefaultWrite.plan(scope: .output, canBeSystemDefault: nil) == [.defaultOutput, .systemOutput])
    }

    @Test func aDeviceThatCannotBeTheSystemDefaultOnlyMovesTheOutput() {
        #expect(AudioDefaultWrite.plan(scope: .output, canBeSystemDefault: false) == [.defaultOutput])
    }

    @Test func onlyTheDefaultWriteDecidesSuccess() {
        #expect(AudioDefaultWrite.succeeded([.defaultOutput: true, .systemOutput: false]))
        #expect(AudioDefaultWrite.succeeded([.defaultOutput: true, .systemOutput: true]))
        #expect(AudioDefaultWrite.succeeded([.defaultOutput: true]))
        #expect(!AudioDefaultWrite.succeeded([.defaultOutput: false]))
        #expect(!AudioDefaultWrite.succeeded([.defaultOutput: false, .systemOutput: true]))
        #expect(AudioDefaultWrite.succeeded([.defaultInput: true]))
        #expect(!AudioDefaultWrite.succeeded([.defaultInput: false]))
        #expect(!AudioDefaultWrite.succeeded([:]))
    }
}
