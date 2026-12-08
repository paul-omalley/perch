import Foundation
import RemapperCore
#if arch(arm64)
import WhisperKit
#endif

/// The speech models on this Mac, in Application Support/TrackballRemapper/Teleprompter/Models (WhisperKit's Hugging Face layout:
/// `models/argmaxinc/whisperkit-coreml/<model>` and the tokenizer under `models/openai/<name>`). Nothing is downloaded except by
/// `download`, which the page calls only after Paul clicks Download; `sizeDescription` never touches the network. Only ids in
/// `WhisperModelCatalog` are ever turned into paths. A model counts as installed once its files and tokenizer are all there and the
/// download finished (a marker file is written last, so an interrupted download is not mistaken for a model).
final class WhisperModelStore {
    static let shared = WhisperModelStore()

    let directory: URL
    private let fm = FileManager.default
    private let lock = NSLock()
    private var downloading: Set<String> = []
    /// What `installed` last found on disk. The Voice hot key reads it on the main thread (where Perch's event tap runs), so the
    /// folders are looked at once (`warm()`, off the main thread as Perch starts) and again only after a download or a removal.
    private var cachedInstalled: [String]?

    /// The files a usable model folder holds.
    static let requiredModelFiles = ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc", "config.json"]
    static let marker = ".perch-installed"

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackballRemapper/Teleprompter/Models", isDirectory: true)) {
        self.directory = directory
    }

    /// The installed models, in catalogue order (remembered: see `cachedInstalled`).
    var installed: [String] {
        if let cached = lock.withLock({ cachedInstalled }) { return cached }
        let found = WhisperModelCatalog.models.map(\.id).filter(isInstalled)
        lock.withLock { cachedInstalled = found }
        return found
    }

    /// Looks at the model folders now, on a background queue, so the first Voice press does not.
    func warm() { DispatchQueue.global(qos: .utility).async { [self] in _ = installed } }

    /// The models on disk may have changed (a download started or finished, a model was removed).
    private func forgetInstalled() { lock.withLock { cachedInstalled = nil } }

    func isInstalled(_ model: String) -> Bool {
        guard let folder = modelFolder(model), let tokenizer = tokenizerFolder(model) else { return false }
        let files = Self.requiredModelFiles + [Self.marker]
        return files.allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
            && fm.fileExists(atPath: tokenizer.appendingPathComponent("tokenizer.json").path)
    }

    /// The model's folder when it is installed.
    func path(for model: String) -> URL? { installed.contains(model) ? modelFolder(model) : nil }

    /// Where WhisperKit looks for the tokenizers (the models folder itself).
    var tokenizerBase: URL { directory }

    func isDownloading(_ model: String) -> Bool { lock.withLock { downloading.contains(model) } }

    /// The size to show next to the model: on disk when it is installed, otherwise the catalogue's figure for the download.
    /// Never asks the network.
    func sizeDescription(for model: String) async -> String? {
        guard let entry = WhisperModelCatalog.model(id: model) else { return nil }
        guard let folder = path(for: model) else { return WhisperModelCatalog.sizeDescription(megabytes: entry.approximateMegabytes) }
        let bytes = await Task.detached(priority: .utility) { Self.size(of: folder) }.value
        return WhisperModelCatalog.sizeDescription(bytes: bytes)
    }

    /// Downloads the model and its tokenizer from Hugging Face. `progress` (0 to 1) arrives on the main thread. Only after an
    /// explicit click. A second call for a model already downloading throws.
    func download(_ model: String, progress: @escaping (Double) -> Void) async throws {
        guard let entry = WhisperModelCatalog.model(id: model), let folder = modelFolder(model) else {
            throw SpeechFollowerError(message: "That speech model is not one Perch offers")
        }
        #if arch(arm64)
        let claimed = lock.withLock { downloading.insert(model).inserted }
        guard claimed else { throw SpeechFollowerError(message: "That speech model is already downloading") }
        defer { lock.withLock { _ = downloading.remove(model) }; forgetInstalled() }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.removeItem(at: folder.appendingPathComponent(Self.marker))
        forgetInstalled()
        let report: @Sendable (Double) -> Void = { value in DispatchQueue.main.async { progress(min(max(value, 0), 1)) } }
        do {
            _ = try await WhisperKit.download(variant: entry.folderName, downloadBase: directory, from: WhisperModelCatalog.repository) { p in
                report(p.fractionCompleted * 0.97)
            }
            // The tokenizer is fetched now too, so starting Voice mode never needs the network.
            _ = try await ModelUtilities.loadTokenizer(for: Self.variant(model), tokenizerFolder: directory)
        } catch {
            Log.info("teleprompter: speech model download failed (\(type(of: error)))")
            throw SpeechFollowerError(message: "The speech model could not be downloaded. Check the connection and try again.")
        }
        guard Self.requiredModelFiles.allSatisfy({ fm.fileExists(atPath: folder.appendingPathComponent($0).path) }) else {
            throw SpeechFollowerError(message: "The speech model download was incomplete. Try again.")
        }
        // Load it once now, so macOS compiles it for this Mac's Neural Engine while Paul is looking at the progress bar rather than
        // the first time Voice mode starts (that took 7 s for base.en and 19 s for small.en in the benchmark; later loads take 0.3 s).
        report(0.98)
        do {
            _ = try await WhisperKit(WhisperKitConfig(modelFolder: folder.path, tokenizerFolder: directory, verbose: false, logLevel: .none,
                                                      prewarm: false, load: true, download: false))
        } catch {
            Log.info("teleprompter: downloaded speech model did not load (\(type(of: error)))")
            throw SpeechFollowerError(message: "The speech model downloaded but could not be loaded. Try downloading it again.")
        }
        try Data().write(to: folder.appendingPathComponent(Self.marker))
        report(1)
        #else
        throw SpeechFollowerError.needsAppleSilicon
        #endif
    }

    /// Deletes a downloaded model (its tokenizer is small and may be shared, so it stays).
    func remove(_ model: String) throws {
        guard let folder = modelFolder(model), !isDownloading(model) else { return }
        defer { forgetInstalled() }
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
    }

    // MARK: Paths

    private func modelFolder(_ model: String) -> URL? {
        WhisperModelCatalog.modelRelativePath(for: model).map { directory.appendingPathComponent($0, isDirectory: true) }
    }

    private func tokenizerFolder(_ model: String) -> URL? {
        WhisperModelCatalog.tokenizerRelativePath(for: model).map { directory.appendingPathComponent($0, isDirectory: true) }
    }

    private static func size(of folder: URL) -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        for case let file as URL in walk {
            let values = try? file.resourceValues(forKeys: Set(keys))
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    #if arch(arm64)
    static func variant(_ model: String) -> ModelVariant {
        switch model {
        case "tiny.en": return .tinyEn
        case "base.en": return .baseEn
        case "small.en": return .smallEn
        default: return .largev3
        }
    }
    #endif
}
