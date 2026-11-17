import RemapperCore

/// The one audio controller the app runs, set by the app delegate at launch. The menu and the Audio settings page both read it from here.
@MainActor
enum AudioRuntime {
    static var controller: AudioController?
}
