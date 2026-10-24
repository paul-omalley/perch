import Foundation

/// Typing a number into a slider's value ("1,5", "95%", "0.5 s", " 12 pt ").
///
/// Everything here is pure so it can be tested: `parse` reads what was typed, and `apply` turns the
/// number into one the slider can really hold (inside its range, on its step), saying so when it had to change it.
public enum NumberEntry {
    // MARK: Reading what was typed

    /// Unit words that may follow the number, longest first so "ms" is not read as "m" then "s".
    private static let unitWords = [
        "percent", "seconds", "second", "minutes", "minute", "ofthepad", "points", "pixels", "point", "pixel",
        "times", "secs", "sec", "mins", "min", "dpi", "cpi", "pts", "pt", "px", "ms", "×", "%", "s", "x",
    ]

    /// The number in `text`, or nil when there is none (empty, or words). Spaces, thousands separators, a trailing
    /// unit or percent sign are ignored, and the decimal point can be a point or a comma.
    ///
    /// A lone comma is a thousands separator when exactly three digits follow it and something other than a
    /// plain zero precedes it ("1,600" is 1600, "0,125" and "2,5" are decimals).
    public static func parse(_ text: String) -> Double? {
        var s = text.lowercased().unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{2009}" && $0 != "\u{202F}" }
            .map(String.init).joined()
        s = s.replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: "\u{2013}", with: "-")
        // Peel units off the end, so "1.5 s" and "2x" and "50 %" all read, and a stray "ms s" does not.
        var peeled = true
        while peeled && !s.isEmpty {
            peeled = false
            for word in unitWords where s.hasSuffix(word) && s.count > word.count {
                s.removeLast(word.count)
                peeled = true
                break
            }
        }
        guard !s.isEmpty else { return nil }
        // A sign may lead; nothing else but digits and separators may remain.
        var sign = 1.0
        if s.first == "-" { sign = -1; s.removeFirst() } else if s.first == "+" { s.removeFirst() }
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }), s.contains(where: \.isNumber) else { return nil }
        guard let canonical = canonicalDecimal(s), let value = Double(canonical), value.isFinite else { return nil }
        return sign * value
    }

    /// "1,600" / "1.600" / "1,234.5" / "0,5" as plain "1600" / "1600" / "1234.5" / "0.5", or nil if the separators make no sense.
    private static func canonicalDecimal(_ s: String) -> String? {
        let commas = s.filter { $0 == "," }.count
        let dots = s.filter { $0 == "." }.count
        if commas == 0 && dots == 0 { return s }
        if commas > 0 && dots > 0 {
            // Both present: the one that comes last is the decimal mark, the other groups thousands.
            guard let lastComma = s.lastIndex(of: ","), let lastDot = s.lastIndex(of: ".") else { return nil }
            let decimalIsDot = lastDot > lastComma
            let group: Character = decimalIsDot ? "," : "."
            let mark: Character = decimalIsDot ? "." : ","
            guard s.filter({ $0 == mark }).count == 1 else { return nil }
            return s.filter { $0 != group }.replacingOccurrences(of: String(mark), with: ".")
        }
        let separator: Character = commas > 0 ? "," : "."
        let parts = s.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        if parts.count > 2 {
            // "1,234,567": every group after the first has to be three digits.
            guard parts.dropFirst().allSatisfy({ $0.count == 3 }), !parts[0].isEmpty else { return nil }
            return parts.joined()
        }
        let (whole, fraction) = (parts[0], parts[1])
        if separator == "," && fraction.count == 3 && !whole.isEmpty && whole != "0" && whole.allSatisfy(\.isNumber) { return whole + fraction }
        return (whole.isEmpty ? "0" : whole) + "." + (fraction.isEmpty ? "0" : fraction)
    }

    // MARK: Fitting it to the slider

    /// `typed` as a value the slider can hold: pulled into `range`, then moved to the nearest multiple of `step` counted from the
    /// range's lower bound (so 0.3...5 with a step of 0.1 allows 0.3, 0.4, ...). The note says what happened when the result
    /// is not what was typed ("Limited to 95", "Rounded to 0.5"), and is nil when it was taken as typed.
    public static func apply(_ typed: Double, range: ClosedRange<Double>, step: Double) -> (value: Double, note: String?) {
        guard typed.isFinite else { return (range.lowerBound, "Limited to \(compact(range.lowerBound))") }
        let lower = range.lowerBound, upper = range.upperBound
        let outside = typed < lower || typed > upper
        var value = min(max(typed, lower), upper)
        if step > 0, step.isFinite {
            var n = (((value - lower) / step) + 0.5 + 1e-9).rounded(.down)
            if lower + n * step > upper + step * 1e-9 { n -= 1 }      // a range that is not a whole number of steps
            value = lower + max(n, 0) * step
        }
        value = tidy(value)
        let moved = abs(value - typed) > max(1e-9, abs(typed) * 1e-9)
        guard moved else { return (value, nil) }
        return (value, (outside ? "Limited to " : "Rounded to ") + compact(value))
    }

    /// Floating point leaves 0.15 as 0.15000000000000002 after a multiply and add; ten decimals are plenty for any slider here.
    static func tidy(_ v: Double) -> Double {
        let scaled = v * 1e10
        guard abs(scaled) < 1e17 else { return v }
        return scaled.rounded() / 1e10
    }

    // MARK: The field while it is being edited

    /// The first printf conversion in a display format ("%.0f", "%+.2f", "%d"), if there is one. "%%" is not one.
    private static func specifier(in format: String) -> Range<String.Index>? {
        var i = format.startIndex
        while i < format.endIndex {
            if format[i] == "%" {
                let next = format.index(after: i)
                if next < format.endIndex, format[next] == "%" { i = format.index(after: next); continue }
                var j = next
                while j < format.endIndex, "+-# 0123456789.".contains(format[j]) { j = format.index(after: j) }
                if j < format.endIndex, "fdi".contains(format[j]) { return i..<format.index(after: j) }
            }
            i = format.index(after: i)
        }
        return nil
    }

    /// What follows the number in a display format: "%.0f%%" gives "%", "%.1f s" gives "s", "%.3f of the pad" gives "of the pad".
    /// A format with no number in it ("Click or Esc") has no unit.
    public static func unit(fromFormat format: String) -> String {
        guard let r = specifier(in: format) else { return "" }
        return String(format[r.upperBound...]).replacingOccurrences(of: "%%", with: "%").trimmingCharacters(in: .whitespaces)
    }

    /// How many decimals the number is shown with: the format's own precision ("%.1f" is 1), else however many the step has.
    public static func decimals(fromFormat format: String, step: Double) -> Int {
        if let r = specifier(in: format) {
            let spec = format[r]
            if let dot = spec.firstIndex(of: ".") {
                let digits = spec[spec.index(after: dot)...].prefix(while: \.isNumber)
                if let n = Int(digits) { return min(n, 8) }
            } else if spec.last == "d" || spec.last == "i" { return 0 }
        }
        guard step > 0, step.isFinite else { return 0 }
        for places in 0...6 where abs(step * pow(10, Double(places)) - (step * pow(10, Double(places))).rounded()) < 1e-6 { return places }
        return 6
    }

    /// The plain number to edit: no unit, no plus sign, the display's decimals.
    public static func plain(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(max(decimals, 0))f", value == 0 ? 0 : value)
    }

    /// A number as short as it can be: 95, 0.5, 0.125 (no trailing zeros).
    public static func compact(_ v: Double) -> String {
        var s = String(format: "%.6f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }
}
