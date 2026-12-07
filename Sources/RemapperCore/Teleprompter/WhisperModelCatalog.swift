import Foundation

// The speech models Voice mode offers, all from Argmax's public WhisperKit Core ML repository on Hugging Face, and where each one
// lands on disk. Only these ids are ever turned into paths, so a setting can never point outside the models folder.
// Sizes and the recommended model come from the Task 10 benchmark (docs/superpowers/specs/2026-12-08-teleprompter-design.md,
// "Left to the builder").

public struct WhisperModel: Equatable, Sendable {
    /// The id stored in `TeleprompterSettings.voiceModel`.
    public let id: String
    public let displayName: String
    /// The download, rounded (measured from the repository listing).
    public let approximateMegabytes: Int
    /// The model's folder in the repository (and on disk).
    public let folderName: String
    /// The Hugging Face repository its tokenizer comes from.
    public let tokenizerRepository: String
}

public enum WhisperModelCatalog {
    public static let repository = "argmaxinc/whisperkit-coreml"

    public static let models: [WhisperModel] = [
        WhisperModel(id: "tiny.en", displayName: "Tiny (English, fastest)", approximateMegabytes: 153,
                     folderName: "openai_whisper-tiny.en", tokenizerRepository: "openai/whisper-tiny.en"),
        WhisperModel(id: "base.en", displayName: "Base (English, smaller and faster)", approximateMegabytes: 147,
                     folderName: "openai_whisper-base.en", tokenizerRepository: "openai/whisper-base.en"),
        WhisperModel(id: "small.en", displayName: "Small (English, recommended)", approximateMegabytes: 487,
                     folderName: "openai_whisper-small.en", tokenizerRepository: "openai/whisper-small.en"),
        WhisperModel(id: "large-v3-turbo", displayName: "Large v3 Turbo (largest, may fall behind)", approximateMegabytes: 646,
                     folderName: "openai_whisper-large-v3-v20240930_turbo_632MB", tokenizerRepository: "openai/whisper-large-v3"),
    ]

    /// The default when nothing is chosen: the most accurate model whose rolling updates stay comfortably inside real time on
    /// Apple silicon (benchmark on an M4 Max: 0.25 to 0.33 s of work per 1 s update; Large v3 Turbo needed 0.53 to 0.61 s).
    public static let recommendedID = "small.en"

    public static func model(id: String) -> WhisperModel? { models.first { $0.id == id } }

    public static func isValid(_ id: String) -> Bool { model(id: id) != nil }

    /// Where WhisperKit's downloader puts the model, relative to the models folder.
    public static func modelRelativePath(for id: String) -> String? {
        model(id: id).map { "models/\(repository)/\($0.folderName)" }
    }

    /// Where the tokenizer is kept, relative to the models folder (WhisperKit's Hugging Face layout).
    public static func tokenizerRelativePath(for id: String) -> String? {
        model(id: id).map { "models/\($0.tokenizerRepository)" }
    }

    /// The model Voice mode runs. A chosen model runs only when it is installed (another is never swapped in silently, so the page
    /// can ask for the download); with nothing chosen (or a name not in the catalogue) the recommended one is used when installed,
    /// otherwise the first installed one in catalogue order. Nil means a download is needed.
    public static func modelToRun(setting: String, installed: [String]) -> String? {
        let have = Set(installed.filter(isValid))
        if isValid(setting) { return have.contains(setting) ? setting : nil }
        if have.contains(recommendedID) { return recommendedID }
        return models.first { have.contains($0.id) }?.id
    }

    /// "about 147 MB", "about 1.6 GB" or "under 1 MB" (decimal units, as macOS shows file sizes).
    public static func sizeDescription(bytes: Int64) -> String? {
        guard bytes >= 0 else { return nil }
        let mb = Double(bytes) / 1_000_000
        if mb < 1 { return "under 1 MB" }
        if mb >= 1000 { return String(format: "about %.1f GB", mb / 1000) }
        return "about \(Int(mb.rounded())) MB"
    }

    public static func sizeDescription(megabytes: Int) -> String? {
        sizeDescription(bytes: Int64(megabytes) * 1_000_000)
    }
}
