import Foundation

/// VIA's public keyboard repository stores each board as a keyboard-layout-editor "keymap" (rows of keys, each labelled
/// with its matrix position), with the USB IDs as hex strings. Perch draws from a plain list of keys, so this turns
/// the repository's form into that list. Definitions that already have the list (QwertyKeys' configurator serves
/// those) pass through unchanged.
public extension VIADefinition {
    enum ImportError: Error, Equatable { case notJSON, noLayout }

    /// The definition as Perch reads it, whichever form it arrived in.
    static func normalised(_ data: Data) throws -> Data {
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ImportError.notJSON }
        guard var layouts = root["layouts"] as? [String: Any] else { throw ImportError.noLayout }
        if root["vendorProductId"] == nil, let ids = usbIDs(in: root) { root["vendorProductId"] = ids.vendorID << 16 | ids.productID }
        if layouts["keys"] == nil {
            guard let keymap = layouts["keymap"] as? [Any] else { throw ImportError.noLayout }
            let parsed = parseKeymap(keymap)
            layouts["keys"] = parsed.keys
            if !parsed.optionKeys.isEmpty { layouts["optionKeys"] = parsed.optionKeys }
            layouts["keymap"] = nil
            root["layouts"] = layouts
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// A definition from either form.
    static func decodeAny(_ data: Data) throws -> VIADefinition { try decode(normalised(data)) }

    /// The USB vendor and product a definition is for, from `vendorProductId` or the repository's `vendorId`/`productId`.
    static func usbIDs(in json: [String: Any]) -> (vendorID: Int, productID: Int)? {
        if let both = json["vendorProductId"] as? Int { return (both >> 16, both & 0xFFFF) }
        func hex(_ any: Any?) -> Int? {
            if let n = any as? Int { return n }
            guard let s = any as? String else { return nil }
            return Int(s.lowercased().hasPrefix("0x") ? String(s.dropFirst(2)) : s, radix: 16)
        }
        guard let v = hex(json["vendorId"]), let p = hex(json["productId"]) else { return nil }
        return (v, p)
    }

    static func usbIDs(in data: Data) -> (vendorID: Int, productID: Int)? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap { usbIDs(in: $0) }
    }

    // MARK: Keyboard-layout-editor keymap

    /// Walks the keymap the way keyboard-layout-editor does: a cursor that moves along each row, properties that apply
    /// to the next key, and rotation about a chosen point.
    private static func parseKeymap(_ rows: [Any]) -> (keys: [[String: Any]], optionKeys: [String: [String: [[String: Any]]]]) {
        var keys: [[String: Any]] = []
        var optionKeys: [String: [String: [[String: Any]]]] = [:]
        var x = 0.0, y = 0.0, r = 0.0, rx = 0.0, ry = 0.0
        for row in rows {
            guard let items = row as? [Any] else { continue }
            var w = 1.0, h = 1.0, decal = false
            for item in items {
                if let props = item as? [String: Any] {
                    func number(_ key: String) -> Double? { (props[key] as? NSNumber)?.doubleValue }
                    if let v = number("r") { r = v }
                    if let v = number("rx") { rx = v; x = v; y = ry }
                    if let v = number("ry") { ry = v; y = v; x = rx }
                    if let v = number("x") { x += v }
                    if let v = number("y") { y += v }
                    if let v = number("w") { w = v }
                    if let v = number("h") { h = v }
                    if let v = props["d"] as? Bool { decal = v }
                    continue
                }
                guard let text = item as? String else { continue }
                defer { x += w; w = 1; h = 1; decal = false }
                let labels = text.components(separatedBy: "\n")
                let position = labels[0].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                guard position.count == 2 else { continue }
                var key: [String: Any] = ["row": position[0], "col": position[1], "x": x, "y": y, "w": w, "h": h, "r": r, "rx": rx, "ry": ry]
                if decal { key["d"] = true }
                // A knob is listed as one key whose position is its push and whose "e<n>" label names the encoder; the
                // turns are stored apart from the matrix.
                // Which label slot holds the option or the knob depends on the file's text alignment: the repository's own
                // files use the ninth and tenth slots, while a firmware repository's `via.json` (the Keyball's, for one)
                // keeps keyboard-layout-editor's default alignment, which puts them in the fourth and fifth.
                if let knob = [9, 4].first(where: { labels.indices.contains($0) && isKnobLabel(labels[$0]) }) { key["ei"] = Int(labels[knob].dropFirst()) ?? 0 }
                if let choice = [8, 3].compactMap({ labels.indices.contains($0) ? optionChoice(labels[$0]) : nil }).first {
                    optionKeys[String(choice[0]), default: [:]][String(choice[1]), default: []].append(key); continue
                }
                keys.append(key)
            }
            y += 1; x = rx
        }
        return (keys, optionKeys)
    }

    private static func isKnobLabel(_ text: String) -> Bool {
        text.hasPrefix("e") && text.dropFirst().allSatisfy(\.isNumber)
    }

    /// `[group, choice]` from a layout-option label, or nil when the text is not one.
    private static func optionChoice(_ text: String) -> [Int]? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let group = parts[0], let choice = parts[1] else { return nil }
        return [group, choice]
    }

    // MARK: Names

    /// Boards with a trackball built in, keyed "vvvv-pppp" (USB vendor and product, lower-case hex). Its pointer shows as
    /// an ordinary mouse with the same USB IDs, so unlike the mouse keys of other keyboards it stays a mouse (kind
    /// `usb-vvvv-pppp`, named "<board> trackball"). Perch shows the two as one device: see `LinkedDevices`. Add a board
    /// here and nowhere else to link it.
    private static let boardsWithPointer: Set<String> = ["5957-0100"]

    /// Boards whose own keycodes are saved in layout files by name (`KBC_RST`) rather than as `CUSTOM(n)`.
    private static let boardsNamingCustomKeycodes: Set<String> = ["5957-0100"]

    /// Split boards, where VIA is only reachable on the half that has the cable.
    private static let splitBoards: Set<String> = ["5957-0100"]

    static func hasPointingDevice(vendorID: Int, productID: Int) -> Bool { boardsWithPointer.contains(String(format: "%04x-%04x", vendorID, productID)) }

    /// The names to write a board's own keycodes under in a saved layout (empty: `CUSTOM(n)`, as for every other board).
    func customNamesForLayouts(vendorID: Int, productID: Int) -> [String] {
        guard Self.boardsNamingCustomKeycodes.contains(String(format: "%04x-%04x", vendorID, productID)) else { return [] }
        return (customKeycodes ?? []).map(\.name)
    }

    static func isSplit(vendorID: Int, productID: Int) -> Bool { splitBoards.contains(String(format: "%04x-%04x", vendorID, productID)) }

    /// The name to show for a keyboard: a few boards have a proper name, and a shouty one (QK ALICE) is tidied.
    static func displayName(vendorID: Int, productID: Int, definitionName: String) -> String {
        let known: [String: String] = ["4f57-4110": "QK Alice Duo", "5957-0100": "Keyball61", "3434-08d0": "Keychron Q13 Max", "3434-0800": "Keychron Q0 Max"]
        if let name = known[String(format: "%04x-%04x", vendorID, productID)] { return name }
        var trimmed = definitionName.trimmingCharacters(in: .whitespaces)
        if vendorID == 0x3434 {
            // Keychron's definitions name the variant ("Keychron Q13 Max ANSI Knob"); the board is the part before it.
            let variant: Set<String> = ["ansi", "iso", "jis", "knob", "encoder", "rgb", "white", "backlight"]
            var words = trimmed.split(separator: " ").map(String.init)
            while let last = words.last, variant.contains(last.lowercased()), words.count > 1 { words.removeLast() }
            trimmed = words.joined(separator: " ")
        }
        guard !trimmed.isEmpty, trimmed == trimmed.uppercased(), trimmed.contains(where: \.isLetter) else { return trimmed }
        return trimmed.split(separator: " ").map { word in
            word.contains(where: \.isNumber) || word.count <= 2 ? String(word) : word.prefix(1) + word.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    /// Does a name look as if nobody chose it (all capitals, as a keyboard reports itself)?
    static func looksUnchosen(_ name: String) -> Bool { !name.isEmpty && name == name.uppercased() && name.contains(where: \.isLetter) }
}

/// Finding a board's definition in VIA's public repository (github.com/the-via/keyboards): the file names say which
/// board they are for, not which USB IDs, so the likely ones are fetched and checked.
public enum VIARepository {
    /// The repository's definition files that probably belong to a board with this name, best first.
    public static func candidates(paths: [String], names: [String], limit: Int = 40) -> [String] {
        let words = Set(names.flatMap { tokens($0) })
        guard !words.isEmpty else { return [] }
        let scored: [(path: String, score: Int)] = paths.compactMap { path in
            guard path.hasPrefix("v3/"), path.hasSuffix(".json") else { return nil }
            // A path word that is a name word scores fully; one folded into a longer name word ("q1" in "q1v2") scores half.
            let score = Set(tokens(path)).reduce(0) { total, t in
                if words.contains(t) { return total + 2 }
                return words.contains { $0.count > t.count && $0.contains(t) } ? total + 1 : total
            }
            return score > 0 ? (path, score) : nil
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.path.count < $1.path.count }.prefix(limit).map(\.path)
    }

    /// The folders of a firmware repository (`q13_max`, `k8_pro`) that probably belong to a board with this name, best first.
    public static func rankDirectories(_ directories: [String], names: [String], limit: Int = 12) -> [String] {
        let words = Set(names.flatMap { tokens($0) })
        guard !words.isEmpty else { return [] }
        let scored: [(dir: String, score: Int)] = directories.compactMap { dir in
            let parts = tokens(dir)
            guard !parts.isEmpty else { return nil }
            let score = Set(parts).reduce(0) { total, t in
                if words.contains(t) { return total + 2 }
                return words.contains { $0.count > t.count && $0.contains(t) } ? total + 1 : total
            }
            // A folder named for fewer words than the board's name (q13 for "Q13 Max") is a worse fit than one that names them all.
            let missing = parts.filter { !words.contains($0) }.count
            return score > 0 ? (dir, score * 10 - missing) : nil
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.dir < $1.dir }.prefix(limit).map(\.dir)
    }

    /// The words of a board's title, for matching against a file name.
    public static func tokensForTitle(_ title: String) -> [String] { tokens(title) }

    /// Lower-case words of a name or path, skipping filler.
    static func tokens(_ text: String) -> [String] {
        let skip: Set<String> = ["v3", "json", "the", "keyboard", "keyboards", "usb", "hid", "via", "qmk", "rgb", "ansi", "iso"]
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 && !skip.contains($0) }
    }
}
