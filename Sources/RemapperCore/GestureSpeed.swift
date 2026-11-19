import Foundation

/// The mouse gesture's Speed setting, in the words the editor shows. Speed is the threshold turned round: a slow gesture needs a
/// long swipe (200 counts), a fast one a short swipe (60 counts), and the default is Options+'s 120. The slider moves 10 counts at a
/// time, from Slow to Fast, so its choices run from the largest threshold to the smallest.
public enum GestureSpeed {
    public static let slowest = 200
    public static let fastest = 60
    public static let standard = 120
    public static let step = 10

    /// Every threshold the slider offers, Slow first.
    public static let thresholds: [Int] = Array(stride(from: slowest, through: fastest, by: -step))

    /// Words for a threshold: Slow at the long end and Fast at the short end, with Medium around the default.
    public static func title(forThreshold threshold: Int) -> String {
        switch threshold {
        case 190...: return "Slow"
        case 150..<190: return "Slower"
        case 100..<150: return "Medium"
        case 70..<100: return "Faster"
        default: return "Fast"
        }
    }

    /// What the editor shows and says: the word and the real number, for example "Medium (120 counts)".
    public static func label(forThreshold threshold: Int) -> String { "\(title(forThreshold: threshold)) (\(threshold) counts)" }
}
