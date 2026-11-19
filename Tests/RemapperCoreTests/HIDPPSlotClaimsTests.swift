import Foundation
import Testing
@testable import RemapperCore

/// A Bolt receiver can show macOS two HID++ interfaces. Each paired device must be looked after through one of them
/// only, or every control would be taken over twice and every press would fire twice.
@Suite struct HIDPPSlotClaimsTests {
    private let bolt = HIDPPReceiverIdentity(locationID: 0x0110_0000, productID: 0xC548, serial: "A1B2C3D4")

    @Test func twoInterfacesOneReceiverOneClaim() {
        var claims = HIDPPSlotClaims()
        let r1 = claims.claim(bolt, index: 1, link: 1)
        #expect(r1)
        let r2 = claims.claim(bolt, index: 1, link: 2)
        #expect(!r2)
        #expect(claims.owner(bolt, index: 1) == 1)
    }

    @Test func sameLinkClaimsAgain() {
        var claims = HIDPPSlotClaims()
        let r3 = claims.claim(bolt, index: 1, link: 1)
        #expect(r3)
        let r4 = claims.claim(bolt, index: 1, link: 1)
        #expect(r4)
        #expect(claims.owner(bolt, index: 1) == 1)
    }

    @Test func twoReceiversBothClaim() {
        var claims = HIDPPSlotClaims()
        let other = HIDPPReceiverIdentity(locationID: 0x0120_0000, productID: 0xC548, serial: "A1B2C3D4")
        let r5 = claims.claim(bolt, index: 1, link: 1)
        #expect(r5)
        let r6 = claims.claim(other, index: 1, link: 2)
        #expect(r6)
        #expect(claims.owner(bolt, index: 1) == 1)
        #expect(claims.owner(other, index: 1) == 2)
    }

    @Test func differentSlotsBothClaim() {
        var claims = HIDPPSlotClaims()
        let r7 = claims.claim(bolt, index: 1, link: 1)
        #expect(r7)
        let r8 = claims.claim(bolt, index: 2, link: 2)
        #expect(r8)
        #expect(claims.owner(bolt, index: 2) == 2)
        #expect(claims.owner(bolt, index: 3) == nil)
    }

    @Test func releaseHandsTheSlotOver() {
        var claims = HIDPPSlotClaims()
        let r9 = claims.claim(bolt, index: 1, link: 1)
        #expect(r9)
        let r10 = claims.claim(bolt, index: 3, link: 1)
        #expect(r10)
        let r11 = claims.claim(bolt, index: 1, link: 2)
        #expect(!r11)
        let freed = claims.release(link: 1)
        #expect(freed.count == 2)
        #expect(freed.allSatisfy { $0.0 == bolt })
        #expect(Set(freed.map(\.1)) == [1, 3])
        #expect(claims.owner(bolt, index: 1) == nil)
        let r12 = claims.claim(bolt, index: 1, link: 2)
        #expect(r12)
        #expect(claims.owner(bolt, index: 1) == 2)
        // A link that holds nothing frees nothing.
        let r13 = claims.release(link: 7).isEmpty
        #expect(r13)
    }

    @Test func serialMismatchIsADifferentReceiver() {
        var claims = HIDPPSlotClaims()
        let twin = HIDPPReceiverIdentity(locationID: bolt.locationID, productID: bolt.productID, serial: "FFFF0000")
        let r14 = claims.claim(bolt, index: 1, link: 1)
        #expect(r14)
        let r15 = claims.claim(twin, index: 1, link: 2)
        #expect(r15)
        #expect(claims.owner(bolt, index: 1) == 1)
        #expect(claims.owner(twin, index: 1) == 2)
    }

    @Test func aMissingSerialStillMatches() {
        // The serial only tells receivers apart when both interfaces report one.
        var claims = HIDPPSlotClaims()
        let noSerial = HIDPPReceiverIdentity(locationID: bolt.locationID, productID: bolt.productID, serial: nil)
        let r16 = claims.claim(bolt, index: 1, link: 1)
        #expect(r16)
        let r17 = claims.claim(noSerial, index: 1, link: 2)
        #expect(!r17)
        #expect(claims.owner(noSerial, index: 1) == 1)
        let otherProduct = HIDPPReceiverIdentity(locationID: bolt.locationID, productID: 0xC52B, serial: nil)
        let r18 = claims.claim(otherProduct, index: 1, link: 3)
        #expect(r18)
    }
}
