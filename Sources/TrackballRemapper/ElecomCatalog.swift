import Foundation

/// The mice ELECOM's own Mouse Assistant supports, read from its data (see
/// `scripts/extract-elecom-catalog.py`): USB product ID, model number, how many buttons, whether it
/// has a wheel and tilt, a picture, and where each control sits in that picture. It lets Perch name
/// and draw an ELECOM mouse it was not built around. Missing (no Mouse Assistant when the app was
/// built) is fine: those mice are then treated like any other.
struct ElecomCatalogEntry: Decodable {
    struct Pin: Decodable { let name: String; let x: Double; let y: Double }
    let pid: Int
    let name: String
    let connect: String
    let buttons: Int
    let wheel: Bool
    let tilt: Bool
    let image: String?
    let crop: [Double]?
    let pins: [Pin]

    /// The name of the picture in the app bundle's Resources (without extension).
    var imageName: String? { image.map { "elecom-\($0)" } }
}

enum ElecomCatalog {
    static let vendorID = 0x056E

    private static let entries: [Int: ElecomCatalogEntry] = {
        guard let url = Bundle.main.url(forResource: "elecom-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([ElecomCatalogEntry].self, from: data) else { return [:] }
        return Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
    }()

    static func entry(productID: Int) -> ElecomCatalogEntry? { entries[productID] }
}
