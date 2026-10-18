import Foundation

/// A macro as VIA's configurator writes it in a saved layout: typed text as is, `{KC_A}` for a tap, `{+KC_LSFT}` and
/// `{-KC_LSFT}` for holding and letting go, `{KC_LCTL,KC_C}` for a chord and `{250}` for a wait in milliseconds. A
/// brace in typed text is written `\{`.
public enum VIAMacroText {
    public static func expression(for actions: [MacroAction], protocolVersion: Int = 12) -> String? {
        var out = ""
        for action in actions {
            switch action {
            case .text(let s): out += s.replacingOccurrences(of: "{", with: "\\{")
            case .tap(let kc): out += "{\(VIAKeycodeNames.name(for: kc, protocolVersion: protocolVersion))}"
            case .down(let kc): out += "{+\(VIAKeycodeNames.name(for: kc, protocolVersion: protocolVersion))}"
            case .up(let kc): out += "{-\(VIAKeycodeNames.name(for: kc, protocolVersion: protocolVersion))}"
            case .delay(let ms): out += "{\(ms)}"
            case .raw: return nil          // bytes Perch does not understand cannot be written as text
            }
        }
        return out
    }

    /// The actions a macro expression stands for, or nil if part of it cannot be read or stored.
    public static func actions(from expression: String) -> [MacroAction]? {
        var out: [MacroAction] = []
        var text = ""
        func flush() { if !text.isEmpty { out.append(.text(text)); text = "" } }
        let chars = Array(expression)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "{" { text.append("{"); i += 2; continue }
            guard c == "{" else {
                guard VIAMacros.isTypable(c) else { return nil }
                text.append(c); i += 1; continue
            }
            guard let close = chars[(i + 1)...].firstIndex(of: "}") else { return nil }
            let body = String(chars[(i + 1)..<close]).trimmingCharacters(in: .whitespaces)
            i = close + 1
            flush()
            if !body.isEmpty, body.allSatisfy(\.isNumber) {
                guard let ms = Int(body) else { return nil }
                out.append(.delay(min(ms, VIAMacros.maxDelay)))
                continue
            }
            let hold = body.first
            let names = (hold == "+" || hold == "-" ? String(body.dropFirst()) : body)
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !names.isEmpty else { continue }
            var codes: [UInt16] = []
            for name in names {
                guard let code = VIAKeycodeNames.code(for: name), code != 0 else { return nil }
                codes.append(code)
            }
            if hold == "+" { out.append(.down(codes[0])) }
            else if hold == "-" { out.append(.up(codes[0])) }
            else if codes.count == 1 { out.append(.tap(codes[0])) }
            else { out += codes.map { .down($0) } + codes.reversed().map { .up($0) } }
        }
        flush()
        return out
    }
}

/// VIA's saved-layout file (`<name>.layout.json`): the keys of every layer by name, the macros as text, and what each
/// knob does. A file written here loads in VIA's configurator, and one written there loads here.
public struct VIALayoutFile: Codable, Equatable, Sendable {
    public var name: String
    public var vendorProductId: Int
    public var layers: [[String]]
    public var macros: [String]?
    /// For each knob, for each layer: what a turn anticlockwise and clockwise do.
    public var encoders: [[[String]]]?

    public init(name: String, vendorProductId: Int, layers: [[String]], macros: [String]? = nil, encoders: [[[String]]]? = nil) {
        self.name = name; self.vendorProductId = vendorProductId; self.layers = layers; self.macros = macros; self.encoders = encoders
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case notALayout
        case differentKeyboard(String)
        case layerCount(file: Int, keyboard: Int)
        case keyCount(layer: Int, file: Int, keyboard: Int)
        case unknownKeycodes([String])
        case macroCount(file: Int, keyboard: Int)
        case macroUnreadable(Int)
        case macroUnstorable(Int)
        case encoderShape
        case olderProtocol(Int)

        public var errorDescription: String? {
            switch self {
            case .notALayout: return "That file is not a saved VIA layout."
            case .differentKeyboard(let n): return "That layout was saved for a different keyboard (\(n))."
            case .layerCount(let f, let k): return "That layout has \(f) layers and this keyboard has \(k)."
            case .keyCount(let l, let f, let k): return "Layer \(l) of that layout has \(f) keys and this keyboard's has \(k)."
            case .unknownKeycodes(let names): return "That layout uses keys Perch cannot read: \(names.prefix(5).joined(separator: ", "))\(names.count > 5 ? " and more" : "")."
            case .macroCount(let f, let k): return "That layout has \(f) macros and this keyboard has \(k)."
            case .macroUnreadable(let i): return "Macro \(i) in that layout could not be read."
            case .macroUnstorable(let i): return "Macro \(i) holds something this keyboard cannot store."
            case .encoderShape: return "The knob settings in that layout do not fit this keyboard."
            case .olderProtocol(let v): return "This keyboard uses an older version of VIA's protocol (\(v)). Perch's key names are for protocol 12 and later, so it will not save or load layouts for it."
            }
        }
    }

    // MARK: Writing

    /// A knob's turns: `[encoder][layer] = (anticlockwise, clockwise)`.
    public typealias EncoderMap = [[(ccw: UInt16, cw: UInt16)]]

    public init(name: String, vendorID: Int, productID: Int, keymap: VIAKeymap, macros: [[MacroAction]]?, encoders: EncoderMap, protocolVersion: Int, customNames: [String] = []) throws {
        let per = keymap.rows * keymap.cols
        let layers = (0..<keymap.layers).map { l in
            (0..<per).map { VIAKeycodeNames.name(for: keymap.codes[l * per + $0], protocolVersion: protocolVersion, custom: customNames) }
        }
        var texts: [String]?
        if let macros {
            texts = try macros.enumerated().map { i, m in
                guard let t = VIAMacroText.expression(for: m, protocolVersion: protocolVersion) else { throw Failure.macroUnstorable(i) }
                return t
            }
        }
        let knobs = encoders.map { $0.map { [VIAKeycodeNames.name(for: $0.ccw, protocolVersion: protocolVersion, custom: customNames),
                                             VIAKeycodeNames.name(for: $0.cw, protocolVersion: protocolVersion, custom: customNames)] } }
        self.init(name: name, vendorProductId: vendorID << 16 | productID, layers: layers, macros: texts, encoders: knobs.isEmpty ? nil : knobs)
    }

    /// The file as text. Keys are set out one matrix row to a line so it can be read and compared.
    public func text(columns: Int) -> String {
        func string(_ s: String) -> String {
            (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        func rows(_ items: [String], indent: String) -> String {
            let width = max(1, columns)
            let lines = stride(from: 0, to: items.count, by: width).map { start in
                indent + items[start..<min(start + width, items.count)].map(string).joined(separator: ", ")
            }
            return lines.joined(separator: ",\n")
        }
        var parts = ["  \"name\": \(string(name))", "  \"vendorProductId\": \(vendorProductId)"]
        if let macros {
            parts.append("  \"macros\": [\n" + macros.map { "    " + string($0) }.joined(separator: ",\n") + "\n  ]")
        }
        parts.append("  \"layers\": [\n" + layers.map { "    [\n" + rows($0, indent: "      ") + "\n    ]" }.joined(separator: ",\n") + "\n  ]")
        if let encoders, !encoders.isEmpty {
            let knobs = encoders.map { knob in
                "    [\n" + knob.map { "      [" + $0.map(string).joined(separator: ", ") + "]" }.joined(separator: ",\n") + "\n    ]"
            }
            parts.append("  \"encoders\": [\n" + knobs.joined(separator: ",\n") + "\n  ]")
        }
        return "{\n" + parts.joined(separator: ",\n") + "\n}\n"
    }

    // MARK: Reading

    public static func read(_ data: Data) throws -> VIALayoutFile {
        guard let file = try? JSONDecoder().decode(VIALayoutFile.self, from: data), !file.name.isEmpty, !file.layers.isEmpty, file.vendorProductId != 0 else {
            throw Failure.notALayout
        }
        return file
    }

    /// What a layout file asks the keyboard to hold.
    public struct Resolved {
        public var keymap: VIAKeymap
        public var macros: [[MacroAction]]?
        public var encoders: EncoderMap?
    }

    /// Check the file against the keyboard and turn its names into codes. Nothing is changed on the keyboard here.
    public func resolve(vendorID: Int, productID: Int, current: VIAKeymap, macroCount: Int, encoderCount: Int, includeMacros: Bool, customNames: [String] = []) throws -> Resolved {
        guard vendorProductId == (vendorID << 16 | productID) else { throw Failure.differentKeyboard(name) }
        guard layers.count == current.layers else { throw Failure.layerCount(file: layers.count, keyboard: current.layers) }
        let per = current.rows * current.cols
        var codes: [UInt16] = []
        var unknown: [String] = []
        func code(_ name: String) -> UInt16 {
            if name.isEmpty { return 0 }
            if let c = VIAKeycodeNames.code(for: name, custom: customNames) { return c }
            if !unknown.contains(name) { unknown.append(name) }
            return 0
        }
        for (l, layer) in layers.enumerated() {
            guard layer.count == per else { throw Failure.keyCount(layer: l, file: layer.count, keyboard: per) }
            codes += layer.map(code)
        }
        var macroList: [[MacroAction]]?
        if includeMacros, let macros {
            guard macros.count == macroCount else { throw Failure.macroCount(file: macros.count, keyboard: macroCount) }
            macroList = try macros.enumerated().map { i, text in
                guard let actions = VIAMacroText.actions(from: text) else { throw Failure.macroUnreadable(i) }
                return actions
            }
        }
        var knobs: EncoderMap?
        if let encoders, encoderCount > 0 {
            guard encoders.count == encoderCount, encoders.allSatisfy({ $0.count == current.layers && $0.allSatisfy { $0.count == 2 } }) else { throw Failure.encoderShape }
            knobs = encoders.map { $0.map { (code($0[0]), code($0[1])) } }
        }
        guard unknown.isEmpty else { throw Failure.unknownKeycodes(unknown) }
        return Resolved(keymap: VIAKeymap(layers: current.layers, rows: current.rows, cols: current.cols, codes: codes), macros: macroList, encoders: knobs)
    }
}
