import Foundation
import RemapperCore

/// Looks a keyboard's definition up in VIA's public repository (github.com/the-via/keyboards). It runs only when the
/// person asks, and only reads public files.
enum KeyboardDefinitionFinder {
    struct NotFound: LocalizedError {
        let board: String
        var errorDescription: String? {
            "No definition for \(board) was found in VIA's public list\(board.isEmpty ? "" : " or, for a Keychron, in Keychron's firmware files"). If its maker publishes one, choose that file instead."
        }
    }

    private static let owner = "the-via/keyboards"

    /// Keychron publishes a VIA definition for each board in its own firmware repository, including the newer wireless
    /// ones (Q Max, K Max...) that are not in VIA's list.
    private static let keychronVendorID = 0x3434
    static let keychronRepo = "Keychron/qmk_firmware"
    static let keychronBranches = ["wireless_playground", "bluetooth_playground"]

    static func find(name: String, maker: String, vendorID: Int, productID: Int) async throws -> Data {
        do {
            return try await findInVIA(name: name, maker: maker, vendorID: vendorID, productID: productID)
        } catch let missing as NotFound {
            guard vendorID == keychronVendorID else { throw missing }
            return try await findInKeychron(name: name, maker: maker, vendorID: vendorID, productID: productID)
        }
    }

    private static func findInKeychron(name: String, maker: String, vendorID: Int, productID: Int) async throws -> Data {
        for branch in keychronBranches {
            let directories = (try? await listing("keyboards/keychron", branch: branch).filter { $0.type == "dir" }.map(\.name)) ?? []
            for directory in VIARepository.rankDirectories(directories, names: [name, maker]) {
                let base = "keyboards/keychron/\(directory)/via_json"
                let files = ((try? await listing(base, branch: branch)) ?? []).filter { $0.name.hasSuffix(".json") }.map(\.name)
                let found: Data? = await withTaskGroup(of: Data?.self) { group in
                    for file in files {
                        group.addTask {
                            guard let url = URL(string: "https://raw.githubusercontent.com/\(keychronRepo)/\(branch)/\(base)/\(file)"),
                                  let data = try? await get(url),
                                  let ids = VIADefinition.usbIDs(in: data), ids.vendorID == vendorID, ids.productID == productID,
                                  (try? VIADefinition.decodeAny(data)) != nil else { return nil }
                            return data
                        }
                    }
                    for await result in group { if let result { group.cancelAll(); return result } }
                    return nil
                }
                if let found { Log.info("found a Keychron definition for \(name) in \(branch)/\(directory)"); return found }
            }
        }
        throw NotFound(board: name)
    }

    struct Entry: Decodable { let name: String; let type: String }

    /// A folder's contents in the Keychron repository.
    static func listing(_ path: String, branch: String) async throws -> [Entry] {
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        let url = URL(string: "https://api.github.com/repos/\(keychronRepo)/contents/\(encoded)?ref=\(branch)")!
        return try JSONDecoder().decode([Entry].self, from: try await get(url))
    }

    private static func findInVIA(name: String, maker: String, vendorID: Int, productID: Int) async throws -> Data {
        let tree = try await get(URL(string: "https://api.github.com/repos/\(owner)/git/trees/master?recursive=1")!)
        guard let root = try JSONSerialization.jsonObject(with: tree) as? [String: Any], let nodes = root["tree"] as? [[String: Any]] else {
            throw NotFound(board: name)
        }
        let paths = nodes.compactMap { $0["path"] as? String }
        // Fetch the likely ones a few at a time and keep the first whose USB IDs match.
        let candidates = VIARepository.candidates(paths: paths, names: [name, maker])
        for batch in stride(from: 0, to: candidates.count, by: 8) {
            let found: (path: String, data: Data)? = await withTaskGroup(of: (String, Data)?.self) { group in
                for path in candidates[batch..<min(batch + 8, candidates.count)] {
                    group.addTask { await Self.definition(at: path, vendorID: vendorID, productID: productID).map { (path, $0) } }
                }
                for await result in group { if let result { group.cancelAll(); return result } }
                return nil
            }
            if let found { Log.info("found a VIA definition for \(name) at \(found.path)"); return found.data }
        }
        throw NotFound(board: name)
    }

    /// One file from the repository, if it is a definition for exactly this USB vendor and product.
    private static func definition(at path: String, vendorID: Int, productID: Int) async -> Data? {
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/master/\(encoded)"),
              let data = try? await get(url),
              let ids = VIADefinition.usbIDs(in: data), ids.vendorID == vendorID, ids.productID == productID,
              (try? VIADefinition.decodeAny(data)) != nil else { return nil }
        return data
    }

    static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Perch", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
