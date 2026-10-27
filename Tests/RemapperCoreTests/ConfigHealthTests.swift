import Foundation
import Testing
@testable import RemapperCore

@Suite("Config health (doctor config.valid)")
struct ConfigHealthTests {
    private func config(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: ConfigStore.encode(AppConfig.default)) as! [String: Any]
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func noFileAndAGoodFileAreFine() throws {
        #expect(ConfigHealth.problems(in: nil).isEmpty)
        #expect(ConfigHealth.problems(in: try ConfigStore.encode(AppConfig.default)).isEmpty)
    }

    @Test func anEmptyOrBrokenFileIsReported() {
        #expect(ConfigHealth.problems(in: Data("  \n".utf8)) == ["The config file is empty."])
        let broken = ConfigHealth.problems(in: Data("{ not json".utf8))
        #expect(broken.count == 1 && broken[0].hasPrefix("The config file could not be read: "))
    }

    @Test func aVersionThisPerchDoesNotKnowIsReported() throws {
        #expect(ConfigHealth.problems(in: try config { $0["version"] = 9 }) == ["The config file is from a newer Perch (version 9; this one reads up to 2)."])
        #expect(ConfigHealth.problems(in: try config { $0["version"] = 0 }) == ["The config file has an unknown version (0)."])
    }

    @Test func aValueOutOfRangeIsReportedByName() throws {
        let data = try config { o in var ring = o["ring"] as! [String: Any]; ring["diameter"] = 9000; o["ring"] = ring }
        #expect(ConfigHealth.problems(in: data) == ["The \"ring\" settings have a value out of range. Perch holds it inside the limit when it uses it."])
    }
}

@Suite("Lookup order")
struct LookupOrderTests {
    @Test func ambiguousCandidatesAreListedByNameCaseInsensitiveOrdinalThenId() {
        // "_" (0x5F) sorts after upper case letters, so compared case-insensitively as upper case "A_B" comes after "AB".
        let list = [RefCandidate(id: "3", name: "a_b one"), RefCandidate(id: "2", name: "aB two"), RefCandidate(id: "1", name: "AB two")]
        guard case .failure(let f) = Ref.resolve(kind: "thing", ref: "a", in: list) else { Issue.record("expected ambiguous"); return }
        let ids = f.details?["candidates"]?.asArray?.compactMap { $0["id"]?.asString }
        #expect(ids == ["1", "2", "3"])
    }
}
