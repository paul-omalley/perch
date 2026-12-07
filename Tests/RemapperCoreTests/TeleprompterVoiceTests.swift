import Testing
import Foundation
@testable import RemapperCore

// Voice mode's pure parts: cleaning Whisper's hypotheses, the model catalogue and its paths, the rolling audio buffer,
// and the decisions the service makes about when the microphone listens and what reaches the aligner.

@Suite struct VoiceTranscriptTests {
    @Test func plainSpeechIsKept() {
        #expect(VoiceTranscript.speech(from: "  Good morning everyone, and thanks for joining.  ") == "Good morning everyone, and thanks for joining.")
    }

    @Test func nonSpeechTagsAreStripped() {
        #expect(VoiceTranscript.clean("[BLANK_AUDIO]") == "")
        #expect(VoiceTranscript.clean("(music) Let's start with the symptom.") == "Let's start with the symptom.")
        #expect(VoiceTranscript.clean("So the first [Music] question is simple.") == "So the first question is simple.")
        #expect(VoiceTranscript.clean(">> Where is the time going?") == "Where is the time going?")
        #expect(VoiceTranscript.clean("<|startoftranscript|><|en|> The fix took one line.<|endoftext|>") == "The fix took one line.")
        #expect(VoiceTranscript.clean("*coughs* Nobody added an index.") == "Nobody added an index.")
        #expect(VoiceTranscript.clean("(upbeat music)\n[ Silence ]\n") == "")
        #expect(VoiceTranscript.speech(from: "[BLANK_AUDIO] (silence)") == nil)
    }

    @Test func unmatchedBracketsKeepTheWords() {
        // A tag that never closes is not a tag: the words stay so the aligner still sees them.
        #expect(VoiceTranscript.clean("the release (added a new column") == "the release (added a new column")
    }

    @Test func silenceHallucinationsAreDroppedOnlyWhenTheyAreTheWholeHypothesis() {
        for h in ["Thanks for watching!", "thank you.", " You ", "Thank you for watching.", "you", "THANK YOU", "[BLANK_AUDIO] Thank you."] {
            #expect(VoiceTranscript.speech(from: h) == nil, "\(h)")
        }
        #expect(VoiceTranscript.speech(from: "Thank you, and I am happy to take questions.") == "Thank you, and I am happy to take questions.")
        #expect(VoiceTranscript.speech(from: "you can find the cause") == "you can find the cause")
        #expect(VoiceTranscript.speech(from: "thanks for joining") == "thanks for joining")
    }
}

@Suite struct VoiceTranscriptTidyTests {
    @Test func signOffSuffixesAreStrippedAfterRealWords() {
        #expect(VoiceTranscript.speech(from: "and that is our roadmap. Thank you for watching this video.") == "and that is our roadmap.")
        #expect(VoiceTranscript.speech(from: "the release went out. Please subscribe.") == "the release went out.")
        #expect(VoiceTranscript.speech(from: "the fix took one line. Thanks for watching! Please subscribe") == "the fix took one line.")
        #expect(VoiceTranscript.speech(from: "the fix took one line, thank you.") == "the fix took one line,")
    }

    @Test func signOffWordsInTheMiddleOfSpeechStay() {
        #expect(VoiceTranscript.speech(from: "thank you for watching the latency graph with me") == "thank you for watching the latency graph with me")
        #expect(VoiceTranscript.speech(from: "Thank you, and I am happy to take questions.") == "Thank you, and I am happy to take questions.")
    }

    @Test func aSignOffTheScriptExpectsIsKept() {
        let expected: ([String]) -> Bool = { $0 == ["thank", "you"] }
        #expect(VoiceTranscript.speech(from: "the whole story and thank you", keepSignOff: expected) == "the whole story and thank you")
        #expect(VoiceTranscript.speech(from: "Thank you.", keepSignOff: expected) == "Thank you.")
        #expect(VoiceTranscript.speech(from: "the whole story. Thanks for watching", keepSignOff: expected) == "the whole story.")
        // A lone "you" is always noise, whatever the script says.
        #expect(VoiceTranscript.speech(from: "you", keepSignOff: { _ in true }) == nil)
    }

    @Test func repetitionLoopsCollapse() {
        #expect(VoiceTranscript.speech(from: "the the the the checkout page") == "the checkout page")
        #expect(VoiceTranscript.speech(from: "it was very very slow") == "it was very very slow")
        #expect(VoiceTranscript.speech(from: "slow, slow. Slow slow") == "slow,")
        #expect(VoiceTranscript.speech(from: "you you you") == nil)
    }
}

@Suite struct WhisperModelCatalogTests {
    @Test func catalogueListsTheEnglishModelsInSizeOrder() {
        let ids = WhisperModelCatalog.models.map(\.id)
        #expect(ids == ["tiny.en", "base.en", "small.en", "large-v3-turbo"])
        #expect(WhisperModelCatalog.models.allSatisfy { !$0.displayName.isEmpty && $0.approximateMegabytes > 0 })
        #expect(Set(ids).count == ids.count)
    }

    @Test func recommendedModelIsInTheCatalogue() {
        #expect(WhisperModelCatalog.model(id: WhisperModelCatalog.recommendedID) != nil)
        #expect(WhisperModelCatalog.recommendedID == "small.en")
    }

    @Test func onlyCatalogueIDsAreValid() {
        #expect(WhisperModelCatalog.isValid("base.en"))
        for bad in ["", "base", "../base.en", "base.en/..", "BASE.EN", "openai_whisper-base.en", "small.en ", "large-v3"] {
            #expect(!WhisperModelCatalog.isValid(bad), "\(bad)")
            #expect(WhisperModelCatalog.modelRelativePath(for: bad) == nil)
            #expect(WhisperModelCatalog.tokenizerRelativePath(for: bad) == nil)
        }
    }

    @Test func pathsFollowWhisperKitsDownloadLayout() {
        #expect(WhisperModelCatalog.modelRelativePath(for: "base.en") == "models/argmaxinc/whisperkit-coreml/openai_whisper-base.en")
        #expect(WhisperModelCatalog.tokenizerRelativePath(for: "base.en") == "models/openai/whisper-base.en")
        #expect(WhisperModelCatalog.modelRelativePath(for: "large-v3-turbo") == "models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3-v20240930_turbo_632MB")
        #expect(WhisperModelCatalog.tokenizerRelativePath(for: "large-v3-turbo") == "models/openai/whisper-large-v3")
        #expect(WhisperModelCatalog.model(id: "small.en")?.folderName == "openai_whisper-small.en")
        #expect(WhisperModelCatalog.repository == "argmaxinc/whisperkit-coreml")
    }

    @Test func choosingTheModelToRun() {
        let r = WhisperModelCatalog.recommendedID
        // Nothing chosen: the recommended one when it is there, otherwise the first installed in catalogue order.
        #expect(WhisperModelCatalog.modelToRun(setting: "", installed: [r, "tiny.en"]) == r)
        #expect(WhisperModelCatalog.modelToRun(setting: "", installed: ["base.en", "tiny.en"]) == "tiny.en")
        #expect(WhisperModelCatalog.modelToRun(setting: "", installed: []) == nil)
        // A chosen model runs only when it is installed; another installed model is never swapped in silently.
        #expect(WhisperModelCatalog.modelToRun(setting: "base.en", installed: ["base.en", r]) == "base.en")
        #expect(WhisperModelCatalog.modelToRun(setting: "base.en", installed: [r]) == nil)
        // A name that is not in the catalogue counts as nothing chosen; installed names outside the catalogue are ignored.
        #expect(WhisperModelCatalog.modelToRun(setting: "../x", installed: [r]) == r)
        #expect(WhisperModelCatalog.modelToRun(setting: "", installed: ["weird"]) == nil)
    }

    @Test func sizeDescriptions() {
        #expect(WhisperModelCatalog.sizeDescription(bytes: 146_700_000) == "about 147 MB")
        #expect(WhisperModelCatalog.sizeDescription(bytes: 1_638_500_000) == "about 1.6 GB")
        #expect(WhisperModelCatalog.sizeDescription(bytes: 400_000) == "under 1 MB")
        #expect(WhisperModelCatalog.sizeDescription(bytes: -5) == nil)
        #expect(WhisperModelCatalog.model(id: "base.en").map { WhisperModelCatalog.sizeDescription(megabytes: $0.approximateMegabytes) } == "about 147 MB")
    }
}

@Suite struct RollingSamplesTests {
    @Test func keepsOnlyTheNewestSamples() {
        var r = RollingSamples(capacity: 5)
        r.append([1, 2, 3])
        r.append([4, 5, 6, 7])
        #expect(r.latest(10) == [3, 4, 5, 6, 7])
        #expect(r.latest(2) == [6, 7])
        #expect(r.count == 5)
        #expect(r.totalAppended == 7)
    }

    @Test func clearEmptiesButKeepsCountingNewAudio() {
        var r = RollingSamples(capacity: 4)
        r.append([1, 2, 3])
        r.clear()
        #expect(r.latest(4).isEmpty && r.count == 0)
        r.append([9])
        #expect(r.latest(4) == [9])
    }

    @Test func aHugeBufferKeepsItsTail() {
        var r = RollingSamples(capacity: 3)
        r.append(Array(0..<1000).map(Float.init))
        #expect(r.latest(3) == [997, 998, 999])
        #expect(r.latest(0).isEmpty && r.latest(-1).isEmpty)
    }

    @Test func loudness() {
        #expect(RollingSamples.rms([]) == 0)
        #expect(RollingSamples.rms([0.5, -0.5, 0.5, -0.5]) == 0.5)
        #expect(RollingSamples.rms([.nan, 1]) == 0)
    }
}

@Suite struct VoiceFollowCoreTests {
    private let words = "Good morning everyone and thanks for joining today I want to walk you through how a small team can find the cause of a slow checkout page".split(separator: " ").map(String.init)

    private func listening(at position: Int = 0) -> VoiceFollowCore {
        var v = VoiceFollowCore(scriptWords: words, position: position)
        _ = v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true))
        return v
    }

    @Test func listensOnlyWhenRunningInVoiceWithTheWindowShowing() {
        typealias C = VoiceFollowCore.Conditions
        #expect(VoiceFollowCore.shouldListen(C(mode: .voice, isRunning: true, isShowing: true, hasWords: true)))
        #expect(!VoiceFollowCore.shouldListen(C(mode: .voice, isRunning: false, isShowing: true, hasWords: true)))     // paused
        #expect(!VoiceFollowCore.shouldListen(C(mode: .voice, isRunning: true, isShowing: false, hasWords: true)))     // hidden
        #expect(!VoiceFollowCore.shouldListen(C(mode: .voice, isRunning: true, isShowing: true, hasWords: false)))     // nothing to read
        #expect(!VoiceFollowCore.shouldListen(C(mode: .pace, isRunning: true, isShowing: true, hasWords: true)))
        #expect(!VoiceFollowCore.shouldListen(C(mode: .manual, isRunning: true, isShowing: true, hasWords: true)))
    }

    @Test func startAndStopAreAskedForOnlyOnChanges() {
        typealias C = VoiceFollowCore.Conditions
        var v = VoiceFollowCore(scriptWords: words, position: 0)
        let on = C(mode: .voice, isRunning: true, isShowing: true, hasWords: true)
        #expect(v.update(on) == .start)
        #expect(v.update(on) == nil)                                                        // already listening
        #expect(v.update(C(mode: .voice, isRunning: false, isShowing: true, hasWords: true)) == .stop)   // Pause
        #expect(v.update(C(mode: .voice, isRunning: false, isShowing: true, hasWords: true)) == nil)
        #expect(v.update(on) == .start)                                                     // Play
        #expect(v.update(C(mode: .manual, isRunning: true, isShowing: true, hasWords: true)) == .stop)  // left Voice mode
        #expect(v.update(on) == .start)
        #expect(v.update(C(mode: .voice, isRunning: true, isShowing: false, hasWords: true)) == .stop)  // hidden
        #expect(!v.isListening)
    }

    @Test func shutdownStopsWhateverTheConditions() {
        var v = listening()
        #expect(v.stopAll() == .stop)
        #expect(v.stopAll() == nil)
        #expect(!v.isListening)
    }

    @Test func heardSpeechMovesTheCursor() {
        var v = listening()
        #expect(v.hear("Good morning everyone and thanks for joining") == 7)
        #expect(v.hear("[BLANK_AUDIO]") == nil)
        #expect(v.hear("Thank you.") == nil)                                        // a silence hallucination never reaches the aligner
    }

    @Test func nothingIsHeardWhileNotListening() {
        var v = VoiceFollowCore(scriptWords: words, position: 0)
        #expect(v.hear("Good morning everyone and thanks for joining") == nil)     // a late result after Pause is dropped
        #expect(v.position == 0)
    }

    @Test func aNudgeReanchorsAndAsksForTheHypothesisToBeCleared() {
        var v = listening()
        #expect(v.hear("Good morning everyone and thanks for joining today") == 8)
        // Paul nudges back to the top: the aligner follows him there and the rolling text is thrown away.
        #expect(v.moved(to: 0) == .clear)
        #expect(v.position == 0)
        // The stale hypothesis must not drag the cursor straight back.
        #expect(v.hear("Good morning everyone and thanks for joining today") == nil)
        #expect(v.position == 0)
    }

    @Test func aNudgeWhilePausedReanchorsWithoutAClear() {
        var v = listening()
        _ = v.hear("Good morning everyone and thanks for joining")
        _ = v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: false, isShowing: true, hasWords: true))
        #expect(v.moved(to: 20) == nil)       // the mic is off, so there is nothing to clear
        #expect(v.position == 20)
        _ = v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true))
        #expect(v.hear("can find the cause of a slow") == 25)
    }

    @Test func aManualMoveToTheCurrentPlaceWhileListeningClearsAndReanchors() {
        var v = listening()
        _ = v.hear("Good morning everyone and thanks for joining")
        #expect(v.moved(to: 7) == .clear)
        #expect(v.position == 7)
        // Re-anchored: the words heard before the move are fenced off, so the same text cannot move the cursor on.
        #expect(v.hear("Good morning everyone and thanks for joining") == nil)
        // New speech after the fenced words still moves it on.
        #expect(v.hear("and thanks for joining today I want to walk you") == 13)
    }

    @Test func aManualMoveWhileNotListeningReanchorsWithNoClear() {
        var v = VoiceFollowCore(scriptWords: words, position: 7)
        #expect(v.moved(to: 7) == nil)
        #expect(v.moved(to: 3) == nil)
        #expect(v.position == 3)
    }

    @Test func aNudgeBackOntoTheMatchedWordIsNotUndoneByTheSameSpeech() {
        // The aligner matched to 7 and the window glided to 9 (look-ahead). Paul nudges back 2 words, onto 7 exactly.
        var v = listening()
        #expect(v.hear("Good morning everyone and thanks for joining") == 7)
        #expect(VoiceEase.target(matched: 7, wordCount: words.count) == 9)
        #expect(v.moved(to: 7) == .clear)
        // The rolling text still holds the same words: nothing may pull the window forward again.
        #expect(v.hear("Good morning everyone and thanks for joining") == nil)
        #expect(v.hear("morning everyone and thanks for joining") == nil)
        #expect(v.position == 7)
    }

    @Test func aNewScriptRebuildsTheAlignerAndClears() {
        var v = listening()
        _ = v.hear("Good morning everyone and thanks for joining")
        let other = ["Thank", "you", "all", "for", "coming", "along", "this", "afternoon"]
        #expect(v.load(scriptWords: other, position: 2) == .clear)
        #expect(v.position == 2)
        #expect(v.hear("Thank you all for coming along") == 6)
    }

    @Test func startingToListenAnchorsAtTheRunsPlace() {
        // Pace ran on to word 20 while the aligner was still at 0; a switch to Voice while running must follow from 20.
        var v = VoiceFollowCore(scriptWords: words, position: 0)
        let on = VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true)
        #expect(v.update(on, anchor: 20) == .start)
        #expect(v.position == 20)
        #expect(v.hear("the cause of a slow checkout") == 26)
    }

    @Test func startingAgainInsideTheGlideKeepsTheAlignersPlace() {
        // Pause then Play with the window up to the look-ahead past the last match: no words are skipped.
        var v = listening()
        _ = v.hear("Good morning everyone and thanks for joining")
        let off = VoiceFollowCore.Conditions(mode: .voice, isRunning: false, isShowing: true, hasWords: true)
        let on = VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true)
        _ = v.update(off, anchor: 9)
        #expect(v.update(on, anchor: 9) == .start)
        #expect(v.position == 7)
        // Further away (or behind) it re-anchors at the run's place.
        _ = v.update(off, anchor: 15)
        #expect(v.update(on, anchor: 15) == .start)
        #expect(v.position == 15)
        _ = v.update(off, anchor: 2)
        #expect(v.update(on, anchor: 2) == .start)
        #expect(v.position == 2)
    }

    @Test func enteringVoiceFromAnotherModeAnchorsToo() {
        var v = VoiceFollowCore(scriptWords: words, position: 0)
        let pace = VoiceFollowCore.Conditions(mode: .pace, isRunning: true, isShowing: true, hasWords: true)
        #expect(v.update(pace, anchor: 12) == nil)
        #expect(v.position == 0)        // not listening: nothing to anchor yet
        #expect(v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true), anchor: 18) == .start)
        #expect(v.position == 18)
    }

    @Test func aHallucinatedSignOffIsNotFollowedButAScriptedOneIs() {
        let ending = "So that is the whole story and thank you".split(separator: " ").map(String.init)
        var v = VoiceFollowCore(scriptWords: ending, position: 4)
        _ = v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true), anchor: 4)
        // "thank you" is the script's own ending here, so it is kept and followed.
        #expect(v.hear("the whole story and thank you") == 9)
        var w = listening()
        // Not in the script near the place: the sign-off is dropped and only the real words count.
        #expect(w.hear("Good morning everyone and thanks for joining. Thanks for watching!") == 7)
    }

    @Test func aFailureStopsListeningUntilAskedAgain() {
        var v = listening()
        v.failed()
        #expect(!v.isListening)
        #expect(v.hear("Good morning everyone and thanks for joining") == nil)
        #expect(v.update(VoiceFollowCore.Conditions(mode: .voice, isRunning: true, isShowing: true, hasWords: true)) == .start)
    }
}

@Suite struct VoiceStartTests {
    @Test func microphoneAccessDecidesTheFirstStep() {
        #expect(VoiceFollowCore.startStep(modelToRun: "base.en", microphone: .authorised) == .start(model: "base.en"))
        #expect(VoiceFollowCore.startStep(modelToRun: "base.en", microphone: .notDetermined) == .requestMicrophone)
        #expect(VoiceFollowCore.startStep(modelToRun: "base.en", microphone: .denied) == .fail(VoiceFollowCore.microphoneDeniedMessage))
        // No model wins over the microphone: Paul is never asked for the mic before there is anything to listen with.
        #expect(VoiceFollowCore.startStep(modelToRun: nil, microphone: .notDetermined) == .fail(VoiceFollowCore.needsModelMessage))
        #expect(VoiceFollowCore.needsModelMessage == "Download a speech model first")
    }
}

@Suite struct VoiceEaseTests {
    @Test func movesPartWayTowardsTheTargetEachFrame() {
        let next = VoiceEase.step(from: 10, to: 20, dt: 1.0 / 60)
        #expect(next > 10 && next < 20)
        // Frame rate does not change where it gets to in the same time.
        var a = 10.0, b = 10.0
        for _ in 0..<60 { a = VoiceEase.step(from: a, to: 20, dt: 1.0 / 60) }
        for _ in 0..<120 { b = VoiceEase.step(from: b, to: 20, dt: 1.0 / 120) }
        #expect(abs(a - b) < 0.001)
        #expect(a > 19)            // most of the way there within a second
    }

    @Test func snapsWhenCloseAndNeverOvershoots() {
        #expect(VoiceEase.step(from: 19.995, to: 20, dt: 1.0 / 60) == 20)
        #expect(VoiceEase.step(from: 10, to: 20, dt: 100) == 20)
        #expect(VoiceEase.step(from: 20, to: 20, dt: 1.0 / 60) == 20)
    }

    @Test func badFramesDoNothing() {
        #expect(VoiceEase.step(from: 10, to: 20, dt: 0) == 10)
        #expect(VoiceEase.step(from: 10, to: 20, dt: -1) == 10)
        #expect(VoiceEase.step(from: 10, to: 20, dt: .nan) == 10)
        #expect(VoiceEase.step(from: 10, to: .infinity, dt: 1.0 / 60) == 10)
    }

    @Test func targetLooksSlightlyAheadWithinTheScript() {
        #expect(VoiceEase.target(matched: 10, wordCount: 100) == Double(10 + VoiceEase.lookAheadWords))
        #expect(VoiceEase.target(matched: 99, wordCount: 100) == 100)
        #expect(VoiceEase.target(matched: 0, wordCount: 0) == 0)
    }
}
