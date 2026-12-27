import XCTest
@testable import RemapperCore

final class LowBatteryAlertsTests: XCTestCase {
    func testOnceAtEachLevelUntilCharged() {
        XCTAssertFalse(LowBatteryAlerts.next(warned: 0, percent: 21, charging: false).notify)
        XCTAssertTrue(LowBatteryAlerts.next(warned: 0, percent: 20, charging: false).notify)
        XCTAssertFalse(LowBatteryAlerts.next(warned: 20, percent: 15, charging: false).notify)
        XCTAssertTrue(LowBatteryAlerts.next(warned: 20, percent: 9, charging: false).notify)
        XCTAssertEqual(LowBatteryAlerts.next(warned: 10, percent: 5, charging: true).warned, 0)
    }
}
