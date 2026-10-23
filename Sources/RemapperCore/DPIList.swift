import Foundation

/// The resolutions a Logitech mouse says it supports.
///
/// The mouse describes them as 16-bit numbers: a plain number is one supported value, and a
/// number whose top three bits are set is a step (the low thirteen bits) that applies up to the
/// number after it. So `200, E032, 1F40` means 200, then every 50 up to 8000. A reply is only a
/// page of the description, so the pages are joined before this reads them, and the whole
/// description ends with a zero.
public enum DPIList {
    /// Every supported value, lowest first.
    public static func values(fromWords words: [UInt16]) -> [Int] {
        var list: [Int] = []
        var i = 0
        while i < words.count {
            let word = Int(words[i])
            if word == 0 { break }
            if word >> 13 == 0b111 {
                let step = word & 0x1FFF
                guard step > 0, i + 1 < words.count, let last = list.last else { break }
                let end = Int(words[i + 1])
                if end > last { list.append(contentsOf: stride(from: last + step, through: end, by: step)) }
                i += 2
            } else {
                list.append(word)
                i += 1
            }
        }
        return list
    }

    /// The same, from the bytes of the replies, two to a number, high byte first.
    public static func values(fromBytes bytes: [UInt8]) -> [Int] {
        var words: [UInt16] = []
        var i = 0
        while i + 1 < bytes.count { words.append(UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])); i += 2 }
        return values(fromWords: words)
    }

    /// The supported value closest to `value`.
    public static func nearest(to value: Int, in list: [Int]) -> Int? {
        list.min { abs($0 - value) < abs($1 - value) }
    }

    /// A number someone typed ("1600", "1,600", "800 dpi") as the closest value the device has, and whether it was exactly that.
    /// Nil when there is no number in it or the device has no list.
    public static func snap(typed: String, in list: [Int]) -> (value: Int, exact: Bool)? {
        guard let wanted = Int(typed.filter(\.isNumber)), let nearest = nearest(to: wanted, in: list) else { return nil }
        return (nearest, nearest == wanted)
    }
}
