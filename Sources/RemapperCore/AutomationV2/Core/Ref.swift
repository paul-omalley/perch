import Foundation

public enum RefMatch: String, Sendable { case id, name, prefix, contains }

public struct RefCandidate: Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
    var json: JSONValue { ["id": .string(id), "name": .string(name)] }
}

public struct RefOptions: Equatable, Sendable {
    /// A fourth step: a name that contains the text (`--fuzzy`).
    public var fuzzy = false
    /// Stop after the exact name (`--exact`).
    public var exact = false
    public init(fuzzy: Bool = false, exact: Bool = false) { self.fuzzy = fuzzy; self.exact = exact }
}

/// The one lookup rule (docs/cli-api-v2.md section 5.2): exact id, exact name, unique name prefix, and with `fuzzy` a name that contains the text.
public enum Ref {
    /// Case folding for names: simple case folding, no accent folding, leading and trailing spaces trimmed.
    public static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive], locale: nil)
    }

    /// The contract's list order (section 2): by name, case-insensitive ordinal (compared as upper case, as the Windows `OrdinalIgnoreCase` does), then by id.
    public static func order(_ a: RefCandidate, _ b: RefCandidate) -> Bool {
        func key(_ s: String) -> String.UnicodeScalarView { s.uppercased().unicodeScalars }
        let (na, nb) = (key(a.name), key(b.name))
        if na.elementsEqual(nb) { return key(a.id).lexicographicallyPrecedes(key(b.id)) }
        return na.lexicographicallyPrecedes(nb)
    }

    public static func resolve(kind: String, ref: String, in list: [RefCandidate], options: RefOptions = RefOptions()) -> Result<(RefCandidate, RefMatch), Failure> {
        if ref.isEmpty { return .failure(.invalid("Give the name or id of a \(kind).", reason: "empty-ref", member: "ref")) }
        let needle = fold(ref)
        if needle.isEmpty { return .failure(.invalid("Give the name or id of a \(kind).", reason: "empty-ref", member: "ref")) }
        let sorted = list.sorted { order($0, $1) }

        func ambiguous(_ matches: [RefCandidate], _ message: String) -> Result<(RefCandidate, RefMatch), Failure> {
            .failure(Failure(.ambiguous, message, details: ["kind": .string(kind), "ref": .string(ref), "candidates": .array(matches.prefix(10).map(\.json))],
                             hint: "Use the id, or more of the name."))
        }

        let byId = sorted.filter { fold($0.id) == needle }
        if byId.count == 1 { return .success((byId[0], .id)) }
        if byId.count > 1 { return ambiguous(byId, "More than one \(kind) has the id \"\(ref)\".") }

        let exactName = sorted.filter { fold($0.name) == needle }
        if exactName.count == 1 { return .success((exactName[0], .name)) }
        if exactName.count > 1 { return ambiguous(exactName, "More than one \(kind) is called \"\(ref)\".") }

        if !options.exact {
            let prefix = sorted.filter { fold($0.name).hasPrefix(needle) }
            if prefix.count == 1 { return .success((prefix[0], .prefix)) }
            if prefix.count > 1 { return ambiguous(prefix, "More than one \(kind) starts with \"\(ref)\".") }
            if options.fuzzy {
                let contains = sorted.filter { fold($0.name).contains(needle) }
                if contains.count == 1 { return .success((contains[0], .contains)) }
                if contains.count > 1 { return ambiguous(contains, "More than one \(kind) contains \"\(ref)\".") }
            }
        }
        var hint: String? = nil
        if !options.fuzzy && !options.exact, sorted.contains(where: { fold($0.name).contains(needle) }) { hint = "A name that only contains the text needs --fuzzy." }
        return .failure(.notFound(kind: kind, ref: ref, hint: hint))
    }
}
