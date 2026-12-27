import Testing
@testable import RemapperCore

struct SlideFollowTests {
    private let deck = [
        ScriptNavigation.Section(title: "Slide 1", level: 1, word: 0),
        ScriptNavigation.Section(title: "Slide 2", level: 1, word: 10),
        ScriptNavigation.Section(title: "Slide 4: Demo", level: 1, word: 30),
    ]

    @Test func countsSlidesEvenWithoutNotes() {
        #expect(SlideFollow.at(deck, position: 0) == 1)
        #expect(SlideFollow.at(deck, position: 25) == 2)
        #expect(SlideFollow.step(slide: 2, delta: 1) == 3)
        #expect(SlideFollow.word(deck, slide: 3) == nil)
        #expect(SlideFollow.word(deck, slide: SlideFollow.step(slide: 3, delta: 1)) == 30)
        #expect(SlideFollow.step(slide: 4, delta: 1) == 5)
        let late = [ScriptNavigation.Section(title: "Slide 2", level: 1, word: 0)]
        #expect(SlideFollow.at(late, position: 0) == 1)
        #expect(SlideFollow.chosen(late, position: 0) == 2)
        #expect(SlideFollow.number("Slides overview") == nil)
    }

    @Test func namesTheCues() {
        #expect(CueKind.of("PAUSE") == .pause)
        #expect(CueKind.of("demo: open the app") == .demo)
        #expect(CueKind.of("Next Slide") == .nextSlide)
        #expect(CueKind.of("demonstrate") == nil)
    }
}
