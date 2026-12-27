import Foundation
import Testing
@testable import RemapperCore

struct UpdateCheckTests {
    @Test func picksTheNewestPublishedMacRelease() {
        let json = """
        [{"tag_name":"v3.0.0-windows"},{"tag_name":"v2.30.0","draft":true},{"tag_name":"v2.9.0"},
         {"tag_name":"v2.24.0","assets":[{"name":"Perch-2.24.0.dmg","browser_download_url":"https://x/p.dmg"}]}]
        """
        let found = UpdateCheck.latestMac(Data(json.utf8))
        #expect(found?.version == "2.24.0")
        #expect(found?.assets["Perch-2.24.0.dmg"]?.absoluteString == "https://x/p.dmg")
        #expect(UpdateCheck.isNewer("2.24.0", than: "2.9.9"))
        #expect(!UpdateCheck.isNewer("2.24.0", than: "2.24.0"))
    }

    @Test func readsTheHashForOneFile() {
        let hash = String(repeating: "a", count: 64)
        let listing = "\(hash)  Perch-2.24.0.dmg\n\(String(repeating: "b", count: 64))  Perch-2.24.0.zip\n"
        #expect(UpdateCheck.sha256(of: "Perch-2.24.0.dmg", in: listing) == hash)
        #expect(UpdateCheck.sha256(of: "other", in: listing) == nil)
    }
}
