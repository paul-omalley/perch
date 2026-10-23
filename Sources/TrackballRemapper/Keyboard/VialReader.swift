import Foundation
import RemapperCore

/// What Perch learns about a Vial keyboard when it connects: who it is and its definition.
struct VialBoardInfo: Equatable {
    var protocolVersion: Int
    var keyboardID: String
    var extras: VialExtras
}

/// Reads a Vial keyboard's identity and definition over its raw-HID channel. Read only: it sends `FE 00`, `FE 01` and `FE 02` and nothing else.
/// Calls block, so make them from a worker queue.
enum VialReader {
    struct ReadFailure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// Does the keyboard answer as Vial? A plain VIA keyboard answers the question with "unhandled" or not at all, and stays a VIA keyboard.
    static func identify(_ transport: VIATransport, timeout: TimeInterval = 0.5, retries: Int = 1) -> Vial.Identity? {
        // A Vial answer, or a VIA keyboard's "unhandled" (FF first, or the request echoed); nothing else counts as the answer to this question.
        let accept: ([UInt8]) -> Bool = { Vial.identity(from: $0) != nil || $0.first == 0xFF || $0.first == Vial.prefix }
        return transport.transact(Vial.requestKeyboardID(), timeout: timeout, retries: retries, accept: accept).flatMap(Vial.identity(from:))
    }

    /// The keyboard's own definition: its size, then the compressed bytes block by block, unpacked and parsed.
    static func readDefinition(_ transport: VIATransport, progress: ((Double) -> Void)? = nil) throws -> VialDefinition {
        guard let size = transport.transact(Vial.requestDefinitionSize(), timeout: 0.7, retries: 1, accept: { Vial.definitionSize(from: $0) != nil }).flatMap(Vial.definitionSize(from:)) else {
            throw ReadFailure(reason: "the keyboard did not give the size of its definition")
        }
        let count = Vial.blockCount(forSize: size)
        var blocks: [[UInt8]] = []
        for block in 0..<count {
            guard let reply = transport.transact(Vial.requestDefinitionBlock(block), timeout: 0.7, retries: 2), reply.count >= Vial.blockSize else {
                throw ReadFailure(reason: "the keyboard stopped answering at block \(block) of \(count)")
            }
            blocks.append(reply)
            progress?(Double(block + 1) / Double(count))
        }
        guard let bytes = Vial.assembleDefinition(blocks: blocks, size: size) else { throw ReadFailure(reason: "the definition came back incomplete") }
        return try VialDefinition.parse(compressed: bytes)
    }
}
