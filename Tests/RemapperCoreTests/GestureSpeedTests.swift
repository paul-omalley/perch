import Testing
@testable import RemapperCore

@Suite("Gesture speed")
struct GestureSpeedTests {
    @Test("Slow is 200 counts and Fast is 60, 10 at a time, the default 120 sits on the slider")
    func theRange() {
        #expect(GestureSpeed.thresholds.first == 200 && GestureSpeed.thresholds.last == 60)
        #expect(GestureSpeed.thresholds.count == 15)
        #expect(zip(GestureSpeed.thresholds, GestureSpeed.thresholds.dropFirst()).allSatisfy { $0 - $1 == 10 })
        #expect(GestureSpeed.thresholds.contains(GestureSpeed.standard) && GestureSpeed.standard == 120)
        #expect(GestureSpeed.standard == Int(GestureSpec.mouseDefaults().threshold))
    }

    @Test("The words run from Slow to Fast as the swipe gets shorter, and they say the real number")
    func words() {
        #expect(GestureSpeed.title(forThreshold: 200) == "Slow" && GestureSpeed.title(forThreshold: 60) == "Fast")
        #expect(GestureSpeed.label(forThreshold: 120) == "Medium (120 counts)")
        let order = ["Slow", "Slower", "Medium", "Faster", "Fast"]
        let titles = GestureSpeed.thresholds.map { GestureSpeed.title(forThreshold: $0) }
        let ranks = titles.map { order.firstIndex(of: $0)! }
        #expect(ranks == ranks.sorted(), "the words only ever go from Slow towards Fast")
        #expect(Set(titles) == Set(order))
        // A threshold from a file or the API outside the slider still has words.
        #expect(GestureSpeed.title(forThreshold: 400) == "Slow" && GestureSpeed.title(forThreshold: 30) == "Fast")
    }
}
