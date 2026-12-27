import Foundation

// Teleprompter: a floating script reader for presenting. The settings live here with no system calls, so they are tested;
// the Mac app does the windows and the keys. Same shape as ZoomToolsSettings: off by default, no hot keys, tolerant decoding, a `clamped` view.

/// One hot key (a macOS key code; nil for none) with its modifier names.
public struct TeleprompterKey: Codable, Equatable, Sendable {
    public var keyCode: Int?
    public var modifiers: [String]

    public init(keyCode: Int? = nil, modifiers: [String] = []) { self.keyCode = keyCode; self.modifiers = modifiers }

    private enum CodingKeys: String, CodingKey { case keyCode, modifiers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let i = try? c.decodeIfPresent(Int.self, forKey: .keyCode) { keyCode = i }
        else if let x = try? c.decodeIfPresent(Double.self, forKey: .keyCode), x.isFinite, abs(x) < 1e9 { keyCode = Int(x.rounded()) }
        else { keyCode = nil }
        modifiers = (try? c.decodeIfPresent([String].self, forKey: .modifiers)) ?? []
    }
}

/// How the script moves: by hand, at a steady pace, or following the voice.
public enum TeleprompterMode: String, Codable, Sendable { case manual, pace, voice }

/// What the cleaner strips from a note before it is read (all on by default).
public struct CleanerOptions: Codable, Equatable, Sendable {
    public var frontMatter: Bool
    public var comments: Bool
    public var callouts: Bool
    public var codeAndQueries: Bool
    public var wikiLinks: Bool
    public var markdown: Bool
    public var directions: Bool
    public var tagsAndTasks: Bool
    public var relatedSections: Bool
    /// Strips the "Name:" at the start of a speaker's turn in a pasted transcript (only names that repeat).
    public var speakerLabels: Bool
    /// Headings whose section is dropped when `relatedSections` is on.
    public var relatedHeadings: [String]
    /// Callout titles whose content is kept as the script when `callouts` is on.
    public var scriptCalloutTitles: [String]

    public static let defaultRelatedHeadings = ["Related", "Links", "References"]
    public static let defaultScriptCalloutTitles = ["Script", "Say"]

    public init(frontMatter: Bool = true, comments: Bool = true, callouts: Bool = true, codeAndQueries: Bool = true, wikiLinks: Bool = true,
                markdown: Bool = true, directions: Bool = true, tagsAndTasks: Bool = true, relatedSections: Bool = true,
                speakerLabels: Bool = true, relatedHeadings: [String] = CleanerOptions.defaultRelatedHeadings, scriptCalloutTitles: [String] = CleanerOptions.defaultScriptCalloutTitles) {
        self.frontMatter = frontMatter; self.comments = comments; self.callouts = callouts; self.codeAndQueries = codeAndQueries
        self.wikiLinks = wikiLinks; self.markdown = markdown; self.directions = directions; self.tagsAndTasks = tagsAndTasks
        self.relatedSections = relatedSections; self.speakerLabels = speakerLabels; self.relatedHeadings = relatedHeadings; self.scriptCalloutTitles = scriptCalloutTitles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CleanerOptions()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        frontMatter = get(.frontMatter, d.frontMatter); comments = get(.comments, d.comments); callouts = get(.callouts, d.callouts)
        codeAndQueries = get(.codeAndQueries, d.codeAndQueries); wikiLinks = get(.wikiLinks, d.wikiLinks); markdown = get(.markdown, d.markdown)
        directions = get(.directions, d.directions); tagsAndTasks = get(.tagsAndTasks, d.tagsAndTasks); relatedSections = get(.relatedSections, d.relatedSections)
        speakerLabels = get(.speakerLabels, d.speakerLabels)
        relatedHeadings = get(.relatedHeadings, d.relatedHeadings); scriptCalloutTitles = get(.scriptCalloutTitles, d.scriptCalloutTitles)
    }

    /// Titles trimmed, blanks dropped, each held to 64 characters and the list to 20.
    var clamped: CleanerOptions {
        var s = self
        func titles(_ list: [String]) -> [String] {
            Array(list.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)) }.filter { !$0.isEmpty }.prefix(20))
        }
        s.relatedHeadings = titles(relatedHeadings)
        s.scriptCalloutTitles = titles(scriptCalloutTitles)
        return s
    }
}

public struct TeleprompterSettings: Codable, Equatable, Sendable {
    /// The hot keys by name (see `keyNames`). A name that is missing has no key, which is how it starts.
    public var keys: [String: TeleprompterKey]
    public var mode: TeleprompterMode
    /// Words per minute for the steady pace: 60 to 300.
    public var wpm: Int
    /// The window's opacity: 0.2 to 1 (shown as 20 to 100 percent).
    public var opacity: Double
    /// Text size in points: 24 to 160.
    public var fontSize: Double
    /// Line height as a multiple of the text size: 1 to 2.5.
    public var lineSpacing: Double
    /// Space either side of the text in points: 0 to 200.
    public var sideMargin: Double
    public var textColor: RGBA
    public var backgroundColor: RGBA
    /// Flip the text left to right (for a mirror in front of the lens).
    public var mirror: Bool
    /// A band that marks the line being read.
    public var guideBand: Bool
    /// Let clicks pass through the window to what is behind it.
    public var clickThrough: Bool
    /// Keep the window out of screen shares and recordings.
    public var excludeFromCapture: Bool
    /// A short count in before the script starts moving.
    public var countdown: Bool
    /// Snap the window to the top centre of its display, under the camera, whenever it is let go. Off to start with: a window that
    /// jumps back after you drag it looks broken until you know why.
    public var snapToTop: Bool
    /// A clicker press steps a sentence at a time rather than a line.
    public var clickerStepsBySentence: Bool
    /// Jump to "# Slide N" as Page Up, Page Down and the arrows change slides in another app.
    public var followSlides: Bool
    /// The voice model's name; empty for none chosen.
    public var voiceModel: String
    /// The microphone's id; empty for the system default.
    public var microphoneID: String
    public var cleaner: CleanerOptions

    /// The hot key names, in the order they are shown.
    public static let keyNames = ["show", "playPause", "faster", "slower", "back", "nextSection", "voice", "clickThrough"]
    public static let wpmRange = 60...300
    public static let opacityRange = 0.2...1.0
    public static let fontSizeRange = 24.0...160.0
    public static let lineSpacingRange = 1.0...2.5
    public static let sideMarginRange = 0.0...200.0
    public static let defaultTextColor = RGBA(1, 1, 1, 1)
    public static let defaultBackgroundColor = RGBA(0, 0, 0, 1)

    public init(keys: [String: TeleprompterKey] = [:], mode: TeleprompterMode = .manual, wpm: Int = 150, opacity: Double = 0.9,
                fontSize: Double = 56, lineSpacing: Double = 1.4, sideMargin: Double = 40,
                textColor: RGBA = TeleprompterSettings.defaultTextColor, backgroundColor: RGBA = TeleprompterSettings.defaultBackgroundColor,
                mirror: Bool = false, guideBand: Bool = true, clickThrough: Bool = false, excludeFromCapture: Bool = true, countdown: Bool = true,
                snapToTop: Bool = false, clickerStepsBySentence: Bool = true, followSlides: Bool = false, voiceModel: String = "", microphoneID: String = "",
                cleaner: CleanerOptions = CleanerOptions()) {
        self.keys = keys; self.mode = mode; self.wpm = wpm; self.opacity = opacity
        self.fontSize = fontSize; self.lineSpacing = lineSpacing; self.sideMargin = sideMargin
        self.textColor = textColor; self.backgroundColor = backgroundColor
        self.mirror = mirror; self.guideBand = guideBand; self.clickThrough = clickThrough; self.excludeFromCapture = excludeFromCapture
        self.countdown = countdown; self.snapToTop = snapToTop; self.clickerStepsBySentence = clickerStepsBySentence
        self.followSlides = followSlides
        self.voiceModel = voiceModel; self.microphoneID = microphoneID; self.cleaner = cleaner
    }

    /// Decodes an entry or gives nothing, so one odd hot key does not lose the others.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Tolerant: a missing or odd key falls back to its default, so a file from Windows or an older build still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TeleprompterSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        func int(_ key: CodingKeys, _ fallback: Int) -> Int {
            if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
            if let x = try? c.decodeIfPresent(Double.self, forKey: key), x.isFinite, abs(x) < 1e9 { return Int(x.rounded()) }
            return fallback
        }
        keys = ((try? c.decodeIfPresent([String: Lossy<TeleprompterKey>].self, forKey: .keys)) ?? nil)?.compactMapValues(\.value) ?? d.keys
        mode = get(.mode, d.mode); wpm = int(.wpm, d.wpm); opacity = get(.opacity, d.opacity)
        fontSize = get(.fontSize, d.fontSize); lineSpacing = get(.lineSpacing, d.lineSpacing); sideMargin = get(.sideMargin, d.sideMargin)
        textColor = get(.textColor, d.textColor); backgroundColor = get(.backgroundColor, d.backgroundColor)
        mirror = get(.mirror, d.mirror); guideBand = get(.guideBand, d.guideBand); clickThrough = get(.clickThrough, d.clickThrough)
        excludeFromCapture = get(.excludeFromCapture, d.excludeFromCapture); countdown = get(.countdown, d.countdown)
        snapToTop = get(.snapToTop, d.snapToTop); clickerStepsBySentence = get(.clickerStepsBySentence, d.clickerStepsBySentence)
        followSlides = get(.followSlides, d.followSlides)
        voiceModel = get(.voiceModel, d.voiceModel); microphoneID = get(.microphoneID, d.microphoneID)
        cleaner = get(.cleaner, d.cleaner)
    }

    public var clamped: TeleprompterSettings {
        var s = self
        func number(_ x: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            min(max(x.isFinite ? x : fallback, range.lowerBound), range.upperBound)
        }
        func colour(_ c: RGBA, _ fallback: RGBA) -> RGBA {
            guard c.r.isFinite, c.g.isFinite, c.b.isFinite else { return fallback }
            return RGBA(min(max(c.r, 0), 1), min(max(c.g, 0), 1), min(max(c.b, 0), 1), 1)
        }
        var known: [String: TeleprompterKey] = [:]
        for name in Self.keyNames {
            if let k = keys[name] { known[name] = TeleprompterKey(keyCode: k.keyCode, modifiers: WindowToolsSettings.cleanModifiers(k.modifiers)) }
        }
        s.keys = known
        s.wpm = min(max(wpm, Self.wpmRange.lowerBound), Self.wpmRange.upperBound)
        s.opacity = number(opacity, Self.opacityRange, 0.9)
        s.fontSize = number(fontSize, Self.fontSizeRange, 56)
        s.lineSpacing = number(lineSpacing, Self.lineSpacingRange, 1.4)
        s.sideMargin = number(sideMargin, Self.sideMarginRange, 40)
        s.textColor = colour(textColor, Self.defaultTextColor)
        s.backgroundColor = colour(backgroundColor, Self.defaultBackgroundColor)
        s.voiceModel = String(voiceModel.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        s.microphoneID = String(microphoneID.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        s.cleaner = cleaner.clamped
        return s
    }
}
