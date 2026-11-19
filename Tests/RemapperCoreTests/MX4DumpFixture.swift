import Foundation

/// Reads reply payloads from the live MX Master 4 dump (docs/research/tools/mx4-dump/dump-2026-11-19.txt),
/// so tests never copy byte strings by hand. A line looks like
/// `0x19B0[0B] fn1 -> 01 28 ...` or `0x19C0[0C] fn1 params 00 -> ...`, with an optional `; label`.
enum MX4Dump {
    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/research/tools/mx4-dump/dump-2026-11-19.txt")

    static func payload(_ feature: UInt16, fn: UInt8, params: [UInt8] = []) throws -> [UInt8] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let prefix = String(format: "0x%04X[", feature)
        for raw in text.split(separator: "\n") {
            let line = String(raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0])
            guard line.hasPrefix(prefix), let arrow = line.range(of: "->") else { continue }
            var head = line[line.index(after: line.firstIndex(of: "]")!)..<arrow.lowerBound]
                .split(separator: " ").map(String.init)
            guard head.first == "fn\(fn)" else { continue }
            head.removeFirst()
            if head.first == "params" { head.removeFirst() }
            guard head.compactMap({ UInt8($0, radix: 16) }) == params else { continue }
            let reply = line[arrow.upperBound...].split(separator: " ").map(String.init)
            if reply.first == "ERROR" { throw Failure(description: "dump has an ERROR reply for \(prefix)\(fn)") }
            return reply.compactMap { UInt8($0, radix: 16) }
        }
        throw Failure(description: "dump has no line for \(prefix) fn\(fn) params \(params)")
    }
}
