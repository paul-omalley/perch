import Foundation

// The command table (docs/schemas/cli-command.schema.json) as Swift types, decoded from the generated JSON.

public struct CliPositional: Codable, Equatable, Sendable {
    public var name: String
    public var type: String
    public var ref: String?
    public var `enum`: [String]?
    public var required: Bool?
    public var variadic: Bool?
    public var description: String?
    public var isRequired: Bool { required ?? true }
}

public struct CliOption: Codable, Equatable, Sendable {
    public var name: String
    public var short: String?
    public var type: String
    public var ref: String?
    public var `enum`: [String]?
    public var min: Double?
    public var max: Double?
    public var `default`: JSONValue?
    public var required: Bool?
    public var repeatable: Bool?
    public var description: String?
    public var legacyNames: [String]?
    /// Accepted but never shown in help, `perch schema` or completion: an old spelling the shared table keeps working.
    public var hidden: Bool?
    /// The required positional this option can be given instead of (`workspace run --name`, `--id`).
    public var standsFor: String?
    public var isHidden: Bool { hidden ?? false }
}

public struct CliRequest: Codable, Equatable, Sendable {
    public struct Rpc: Codable, Equatable, Sendable { public var command: String }
    public var method: String
    public var route: String
    public var query: [String: String]?
    public var body: [String: String]?
    public var bodyFromFile: String?
    public var rpc: Rpc?
}

public struct CliColumn: Codable, Equatable, Sendable { public var header: String; public var path: String; public var width: Int? }

public struct CliOutput: Codable, Equatable, Sendable {
    public var kind: String?
    public var itemsPath: String?
    public var columns: [CliColumn]?
    public var quietPath: String?
}

public struct CliExample: Codable, Equatable, Sendable { public var command: String; public var description: String }

public struct CliCommand: Codable, Equatable, Sendable {
    public var path: [String]
    public var summary: String
    public var description: String?
    public var area: String?
    public var positionals: [CliPositional]?
    public var options: [CliOption]?
    public var request: CliRequest?
    public var tier: String
    public var async: Bool?
    public var dryRun: Bool?
    public var confirm: Bool?
    public var platforms: [String]
    public var output: CliOutput?
    public var legacyJson: Bool?
    public var aliases: [[String]]?
    public var examples: [CliExample]?
    public var exitCodes: [Int]?

    public var name: String { path.joined(separator: " ") }
    public var isLegacy: Bool { legacyJson ?? false }
    public var isDestructive: Bool { tier == "destructive" || (confirm ?? false) }
    public var tierValue: Tier { Tier(rawValue: tier) ?? .guarded }
    /// The options help, `perch schema` and completion show.
    public var shownOptions: [CliOption] { (options ?? []).filter { !$0.isHidden } }
}

/// The merged table and what can be asked of it.
public struct CliTable {
    public let commands: [CliCommand]

    public init(commands: [CliCommand]) { self.commands = commands }

    /// The table generated from docs/schemas/cli/*.json.
    public static let standard: CliTable = CliTable(json: CliTableData.json)

    public init(json: String) {
        let decoded = (try? JSONDecoder().decode([CliCommand].self, from: Data(json.utf8))) ?? []
        self.init(commands: decoded)
    }

    public func command(at path: [String]) -> CliCommand? {
        commands.first { $0.path == path || ($0.aliases ?? []).contains(path) }
    }

    /// The commands whose path starts with `prefix` and is exactly one word longer.
    public func children(of prefix: [String]) -> [CliCommand] {
        commands.filter { $0.path.count == prefix.count + 1 && Array($0.path.prefix(prefix.count)) == prefix }
    }

    /// Whether anything lives below this path (it is a group).
    public func hasChildren(_ prefix: [String]) -> Bool { !children(of: prefix).isEmpty }

    /// Top-level words in table order.
    public var topLevel: [CliCommand] { commands.filter { $0.path.count == 1 } }

    /// The longest table path that starts the given words (and the command at it).
    public func longestMatch(_ words: [String]) -> (command: CliCommand, length: Int)? {
        var k = words.count
        while k > 0 {
            if let c = command(at: Array(words.prefix(k))) { return (c, k) }
            k -= 1
        }
        return nil
    }

    /// The command tree as JSON for `perch schema`.
    public func schemaJSON() -> JSONValue {
        let items: [JSONValue] = commands.compactMap { c in
            var shown = c
            if c.options != nil { shown.options = c.shownOptions.isEmpty ? nil : c.shownOptions }
            return (try? JSONValue.of(shown)).map { $0 }
        }
        return ["format": "perch.cli-schema", "apiVersion": .string(AutomationAPI.version), "commands": .array(items)]
    }
}
