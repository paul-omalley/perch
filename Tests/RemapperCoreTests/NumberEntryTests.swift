@testable import RemapperCore
import Testing

@Suite("Typing a number into a slider: reading it")
struct NumberEntryParseTests {
    @Test func plainNumbers() {
        #expect(NumberEntry.parse("95") == 95)
        #expect(NumberEntry.parse("0.5") == 0.5)
        #expect(NumberEntry.parse(".5") == 0.5)
        #expect(NumberEntry.parse("5.") == 5)
        #expect(NumberEntry.parse("  12  ") == 12)
        #expect(NumberEntry.parse("1 2") == 12)
    }

    @Test func signs() {
        #expect(NumberEntry.parse("-0.25") == -0.25)
        #expect(NumberEntry.parse("+0.25") == 0.25)
        #expect(NumberEntry.parse("\u{2212}3") == -3)
    }

    @Test func unitsAreIgnored() {
        #expect(NumberEntry.parse("2.5 s") == 2.5)
        #expect(NumberEntry.parse("2.5s") == 2.5)
        #expect(NumberEntry.parse("250 ms") == 250)
        #expect(NumberEntry.parse("120 pt") == 120)
        #expect(NumberEntry.parse("120px") == 120)
        #expect(NumberEntry.parse("1.5x") == 1.5)
        #expect(NumberEntry.parse("800 DPI") == 800)
        #expect(NumberEntry.parse("20 min") == 20)
        #expect(NumberEntry.parse("3 seconds") == 3)
        #expect(NumberEntry.parse("0.05 of the pad") == 0.05)
    }

    @Test func percentSigns() {
        #expect(NumberEntry.parse("95%") == 95)
        #expect(NumberEntry.parse(" 50 % ") == 50)
        #expect(NumberEntry.parse("-10%") == -10)
    }

    @Test func thousandsCommas() {
        #expect(NumberEntry.parse("1,600") == 1600)
        #expect(NumberEntry.parse("1,234,567") == 1234567)
        #expect(NumberEntry.parse("1,234.5") == 1234.5)
        #expect(NumberEntry.parse("1.234,5") == 1234.5)
        #expect(NumberEntry.parse("1.234.567") == 1234567)
        #expect(NumberEntry.parse("65,535") == 65535)
    }

    @Test func aDecimalComma() {
        #expect(NumberEntry.parse("0,5") == 0.5)
        #expect(NumberEntry.parse("2,5") == 2.5)
        #expect(NumberEntry.parse("1,25") == 1.25)
        #expect(NumberEntry.parse("0,125") == 0.125)
        #expect(NumberEntry.parse(",5") == 0.5)
        #expect(NumberEntry.parse("1,5 s") == 1.5)
    }

    @Test func emptyAndNonsenseAreRejected() {
        for text in ["", "   ", "abc", "s", "%", "ms", "-", "+", ".", ",", "..", "1.2.3", "1,2,3", "12abc", "abc12", "1e3", "0x10", "--5", "5-", "1,23,456", "1,2.3,4", "Click or Esc", "\u{221E}"] {
            #expect(NumberEntry.parse(text) == nil, "\(text) should not read as a number")
        }
    }

    @Test func largeValuesRead() {
        #expect(NumberEntry.parse("1000000000000") == 1e12)
        #expect(NumberEntry.parse("99,999,999") == 99_999_999)
        #expect(NumberEntry.parse(String(repeating: "9", count: 400)) == nil)      // infinite is no number
    }
}

@Suite("Typing a number into a slider: fitting it")
struct NumberEntryApplyTests {
    @Test func aValueOnTheStepIsTakenAsTyped() {
        let r = NumberEntry.apply(50, range: 10...95, step: 5)
        #expect(r.value == 50 && r.note == nil)
    }

    @Test func aboveTheRangeIsLimited() {
        let r = NumberEntry.apply(200, range: 10...95, step: 5)
        #expect(r.value == 95)
        #expect(r.note == "Limited to 95")
    }

    @Test func belowTheRangeIsLimited() {
        let r = NumberEntry.apply(-4, range: 10...95, step: 5)
        #expect(r.value == 10)
        #expect(r.note == "Limited to 10")
    }

    @Test func offTheStepIsRounded() {
        let r = NumberEntry.apply(0.7, range: 1...30, step: 0.5)
        #expect(r.value == 1 && r.note == "Limited to 1")
        let s = NumberEntry.apply(7.3, range: 1...30, step: 0.5)
        #expect(s.value == 7.5 && s.note == "Rounded to 7.5")
        let t = NumberEntry.apply(7.2, range: 1...30, step: 0.5)
        #expect(t.value == 7 && t.note == "Rounded to 7")
    }

    @Test func halfwayRoundsUp() {
        #expect(NumberEntry.apply(7.25, range: 1...30, step: 0.5).value == 7.5)
        #expect(NumberEntry.apply(0.175, range: 0...1, step: 0.05).value == 0.2)
        #expect(NumberEntry.apply(12.5, range: 0...100, step: 5).value == 15)
    }

    @Test func aLowerBoundThatIsNotAMultipleOfTheStep() {
        // 0.3...5 in tenths allows 0.3, 0.4 ... and 12 steps of 0.5 from 1.25 land on .25 and .75
        #expect(NumberEntry.apply(2.04, range: 0.3...5, step: 0.1).value == 2.0)
        #expect(NumberEntry.apply(0.33, range: 0.3...5, step: 0.1).value == 0.3)
        let r = NumberEntry.apply(2, range: 1.25...8, step: 0.5)
        #expect(r.value == 1.75 || r.value == 2.25)
        #expect(NumberEntry.apply(3, range: 12...200, step: 2).value == 12)
        #expect(NumberEntry.apply(33, range: 30...400, step: 5).value == 35)
        #expect(NumberEntry.apply(31, range: 30...400, step: 5).value == 30)
    }

    @Test func aStepOfPointZeroFive() {
        for (typed, expected) in [(0.15, 0.15), (0.35, 0.35), (0.6, 0.6), (1.05, 1.05), (0.7, 0.7), (0.3, 0.3), (0.45, 0.45)] {
            let r = NumberEntry.apply(typed, range: 0...2, step: 0.05)
            #expect(r.value == expected && r.note == nil, "\(typed) should sit on the 0.05 step")
        }
        let r = NumberEntry.apply(0.37, range: 0...2, step: 0.05)
        #expect(r.value == 0.35 && r.note == "Rounded to 0.35")
        // 0.05 steps from 0.5, the contrast slider
        #expect(NumberEntry.apply(1.23, range: 0.5...1.5, step: 0.05).value == 1.25)
    }

    @Test func aStepOfAHalf() {
        let r = NumberEntry.apply(2.74, range: 1...24, step: 0.5)
        #expect(r.value == 2.5 && r.note == "Rounded to 2.5")
        #expect(NumberEntry.apply(2.75, range: 1...24, step: 0.5).value == 3)
        #expect(NumberEntry.apply(2.5, range: 1...24, step: 0.5).note == nil)
    }

    @Test func tinyStepsKeepTheirPrecision() {
        let r = NumberEntry.apply(0.0449, range: 0.01...0.1, step: 0.005)
        #expect(r.value == 0.045)
        #expect(NumberEntry.apply(0.1234, range: 0.05...0.4, step: 0.01).value == 0.12)
        #expect(NumberEntry.apply(0.12, range: 0.05...0.4, step: 0.01).note == nil)
    }

    @Test func negativeRanges() {
        let r = NumberEntry.apply(-0.23, range: -0.5...0.5, step: 0.05)
        #expect(r.value == -0.25 && r.note == "Rounded to -0.25")
        let low = NumberEntry.apply(-2, range: -0.5...0.5, step: 0.05)
        #expect(low.value == -0.5 && low.note == "Limited to -0.5")
        #expect(NumberEntry.apply(0.5, range: -0.5...0.5, step: 0.05).note == nil)
        #expect(NumberEntry.apply(0.01, range: -0.5...0.5, step: 0.05).value == 0)
        #expect(NumberEntry.apply(-7, range: -20 ... -5, step: 1).value == -7)
    }

    @Test func largeValuesAreLimited() {
        let r = NumberEntry.apply(1e12, range: 0...600, step: 10)
        #expect(r.value == 600 && r.note == "Limited to 600")
        let big = NumberEntry.apply(123_456, range: 0...1_000_000, step: 1000)
        #expect(big.value == 123_000)
        let negative = NumberEntry.apply(-1e12, range: 0...600, step: 10)
        #expect(negative.value == 0 && negative.note == "Limited to 0")
    }

    @Test func aRangeThatIsNotAWholeNumberOfSteps() {
        // 0...1 in steps of 0.3 holds 0, 0.3, 0.6, 0.9: typing 1 gets the biggest it can hold, not something above the range.
        let r = NumberEntry.apply(1, range: 0...1, step: 0.3)
        #expect(r.value == 0.9)
        #expect(r.note == "Rounded to 0.9")
        #expect(NumberEntry.apply(60, range: 5...100, step: 10).value == 55 || NumberEntry.apply(60, range: 5...100, step: 10).value == 65)
    }

    @Test func noStepMeansNoRounding() {
        let r = NumberEntry.apply(3.14159, range: 0...10, step: 0)
        #expect(abs(r.value - 3.14159) < 1e-9 && r.note == nil)
        #expect(NumberEntry.apply(30, range: 0...10, step: 0).value == 10)
    }

    @Test func aNumberThatIsNotFinite() {
        let r = NumberEntry.apply(.nan, range: 5...10, step: 1)
        #expect(r.value == 5)
        #expect(r.note == "Limited to 5")
    }

    @Test func typedThenParsedEndToEnd() throws {
        let typed = try #require(NumberEntry.parse("1,5 s"))
        let r = NumberEntry.apply(typed, range: 1...30, step: 0.5)
        #expect(r.value == 1.5 && r.note == nil)
        let pct = try #require(NumberEntry.parse("100%"))
        #expect(NumberEntry.apply(pct, range: 10...95, step: 5).note == "Limited to 95")
        let spotlight = try #require(NumberEntry.parse("0"))
        #expect(NumberEntry.apply(spotlight, range: 0...20, step: 1).value == 0)
    }
}

@Suite("Typing a number into a slider: the field")
struct NumberEntryFieldTests {
    @Test func theUnitFollowsTheNumber() {
        #expect(NumberEntry.unit(fromFormat: "%.0f%%") == "%")
        #expect(NumberEntry.unit(fromFormat: "%.1f s") == "s")
        #expect(NumberEntry.unit(fromFormat: "%.0f pt") == "pt")
        #expect(NumberEntry.unit(fromFormat: "%.0f min") == "min")
        #expect(NumberEntry.unit(fromFormat: "%.2fx") == "x")
        #expect(NumberEntry.unit(fromFormat: "%.3f of the pad") == "of the pad")
        #expect(NumberEntry.unit(fromFormat: "%d CPI") == "CPI")
        #expect(NumberEntry.unit(fromFormat: "%+.2f") == "")
        #expect(NumberEntry.unit(fromFormat: "%.0f") == "")
    }

    @Test func aFormatWithNoNumberHasNoUnit() {
        #expect(NumberEntry.unit(fromFormat: "Click or Esc") == "")
        #expect(NumberEntry.unit(fromFormat: "none") == "")
        #expect(NumberEntry.unit(fromFormat: "100%%") == "")
    }

    @Test func decimalsComeFromTheFormatThenTheStep() {
        #expect(NumberEntry.decimals(fromFormat: "%.0f%%", step: 0.5) == 0)
        #expect(NumberEntry.decimals(fromFormat: "%.1f s", step: 1) == 1)
        #expect(NumberEntry.decimals(fromFormat: "%+.2f", step: 0.05) == 2)
        #expect(NumberEntry.decimals(fromFormat: "%.3f of the pad", step: 0.005) == 3)
        #expect(NumberEntry.decimals(fromFormat: "%d CPI", step: 1) == 0)
        #expect(NumberEntry.decimals(fromFormat: "Click or Esc", step: 1) == 0)
        #expect(NumberEntry.decimals(fromFormat: "none", step: 0.25) == 2)
        #expect(NumberEntry.decimals(fromFormat: "Click or Esc", step: 0.5) == 1)
    }

    @Test func thePlainNumberHasNoUnitOrPlus() {
        #expect(NumberEntry.plain(95, decimals: 0) == "95")
        #expect(NumberEntry.plain(0.5, decimals: 2) == "0.50")
        #expect(NumberEntry.plain(-0.25, decimals: 2) == "-0.25")
        #expect(NumberEntry.plain(0, decimals: 1) == "0.0")
        #expect(NumberEntry.plain(-0.0, decimals: 1) == "0.0")
    }

    @Test func whatTheFieldShowsReadsBackAsTheSameValue() throws {
        for (value, format, step) in [(7.5, "%.1f s", 0.5), (0.35, "%+.2f", 0.05), (95.0, "%.0f%%", 5.0), (0.045, "%.3f of the pad", 0.005)] {
            let shown = NumberEntry.plain(value, decimals: NumberEntry.decimals(fromFormat: format, step: step))
            #expect(NumberEntry.parse(shown) == value)
        }
    }

    @Test func compactNumbers() {
        #expect(NumberEntry.compact(95) == "95")
        #expect(NumberEntry.compact(0.5) == "0.5")
        #expect(NumberEntry.compact(0.125) == "0.125")
        #expect(NumberEntry.compact(-0.0) == "0")
        #expect(NumberEntry.compact(1200) == "1200")
    }
}
