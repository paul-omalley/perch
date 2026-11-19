import Foundation

/// Which receiver a HID++ interface belongs to. A Bolt receiver can show macOS two HID++ interfaces; both report the
/// same USB location and product ID, and the same serial when they report one.
public struct HIDPPReceiverIdentity: Hashable, Sendable {
    public let locationID: Int
    public let productID: Int
    public let serial: String?

    public init(locationID: Int, productID: Int, serial: String?) {
        self.locationID = locationID; self.productID = productID; self.serial = serial
    }

    /// Two interfaces are the same receiver when location ID and product ID match, and the serial too when both have one.
    /// (Not `==`: a missing serial matches any serial, which is not an equivalence, so it cannot be the Hashable equality.)
    public func isSameReceiver(as other: HIDPPReceiverIdentity) -> Bool {
        guard locationID == other.locationID, productID == other.productID else { return false }
        if let a = serial, let b = other.serial { return a == b }
        return true
    }
}

/// Which interface (link) looks after each slot of a receiver, so a device paired to a receiver that shows two
/// interfaces is found, and its controls taken over, through one of them only. The first link to claim a slot keeps
/// it until that link goes away.
public struct HIDPPSlotClaims: Sendable {
    private struct Claim: Sendable {
        let receiver: HIDPPReceiverIdentity
        let index: UInt8
        let link: Int
    }
    private var claims: [Claim] = []

    public init() {}

    /// True for the first link to claim the slot, and again for that same link; false for any other link.
    public mutating func claim(_ receiver: HIDPPReceiverIdentity, index: UInt8, link: Int) -> Bool {
        if let current = owner(receiver, index: index) { return current == link }
        claims.append(Claim(receiver: receiver, index: index, link: link))
        return true
    }

    /// Give up every slot the link held (it has gone away), and say which ones were freed.
    public mutating func release(link: Int) -> [(HIDPPReceiverIdentity, UInt8)] {
        let freed = claims.filter { $0.link == link }.map { ($0.receiver, $0.index) }
        claims.removeAll { $0.link == link }
        return freed
    }

    /// The link that holds the slot, if any.
    public func owner(_ receiver: HIDPPReceiverIdentity, index: UInt8) -> Int? {
        claims.first { $0.index == index && $0.receiver.isSameReceiver(as: receiver) }?.link
    }
}
