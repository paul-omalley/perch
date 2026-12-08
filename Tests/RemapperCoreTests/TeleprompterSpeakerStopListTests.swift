import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterSpeakerStopListTests {
    private func spoken(_ raw: String) -> [String] {
        ScriptCleaner.clean(raw, options: CleanerOptions()).blocks.compactMap { if case .spoken(let t) = $0 { return t } else { return nil } }
    }

    @Test func structureLabelsThatRepeatAreKept() {
        #expect(spoken("Time: 5 minutes\n\nTopic: intro\n\nTime: 10 minutes\n\nTopic: demo") == ["Time: 5 minutes", "Topic: intro", "Time: 10 minutes", "Topic: demo"])
        #expect(spoken("Pros: fast\n\nCons: pricey\n\nPros: simple\n\nCons: new") == ["Pros: fast", "Cons: pricey", "Pros: simple", "Cons: new"])
        #expect(spoken("Next Steps: ship\n\nNext Steps: test") == ["Next Steps: ship", "Next Steps: test"])
    }

    @Test func realNamesStillGoWhenTheyRepeat() {
        #expect(spoken("Paul: One.\nAlex: Two.\nPaul: Three.\nAlex: Four.") == ["One.", "Two.", "Three.", "Four."])
    }
}
