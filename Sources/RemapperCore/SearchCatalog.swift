import Foundation

// The hand-kept part of what Search can find: every page, and the settings people look for most. What exists right now (workspaces, devices,
// the automation commands) is added by the app. A setting's `anchor` is the id of its row on the page: the page scrolls to it and lights it
// up, and a test checks that every anchor here is attached to a row in the app's source, so a renamed row cannot silently break a result.
// Windows can use the same list; the destinations are plain names.

public enum SearchCatalog {
    // The names pages go by in a breadcrumb.
    public static let presenting = "Presenting"
    public static let input = "Mouse & keyboard"
    public static let desktop = "Desktop & windows"
    public static let media = "Sound & displays"
    public static let perch = "Perch"
    public static let devices = "Your devices"

    /// A page of Perch's own.
    private static func page(_ id: String, _ title: String, _ symbol: String, _ destination: SearchDestination, _ crumb: [String], _ words: [String] = []) -> SearchEntry {
        SearchEntry(id: "page:\(id)", title: title, keywords: words, breadcrumb: crumb, destination: destination, kind: .page, symbol: symbol)
    }

    public static let pages: [SearchEntry] = [
        page("home", "Home", "house", .home, [], ["quick actions", "start"]),
        page("hub.presenting", "Presenting", "sparkles.rectangle.stack", .hub("presenting"), [], ["tools for showing your screen", "present", "talk", "demo"]),
        page("hub.input", "Mouse & keyboard", "keyboard", .hub("input"), [], ["every device", "global", "shared settings"]),
        page("hub.desktop", "Desktop & windows", "rectangle.3.group", .hub("desktop"), [], ["windows", "tidy up"]),
        page("hub.media", "Sound & displays", "display.2", .hub("media"), [], ["audio", "monitors"]),
        page("hub.perch", "Perch", "gearshape", .hub("perch"), [], ["app settings"]),
        page("hub.devices", "Your devices", "computermouse", .hub("devices"), [], ["mice", "keyboards", "trackball", "mouse"]),
        // Presenting
        page("effects", "Effects", "circle.dashed", .page("effects"), [presenting], ["spotlight", "magnifier", "cursor ring", "highlight the pointer"]),
        page("keystrokes", "Keystrokes", "keyboard", .page("keystrokes"), [presenting], ["key caps", "keyboard sounds", "show keys", "typing"]),
        page("keepAwake", "Keep Awake", "cup.and.saucer", .page("keepAwake"), [desktop], ["stop sleep", "caffeinate", "no sleep", "awake"]),
        page("desktop", "Hide Desktop and Focus Dim", "rectangle.dashed", .page("desktop"), [desktop], ["desktop icons", "dim", "focus", "hide icons"]),
        page("mirror", "Mirror", "person.crop.circle", .page("mirror"), [presenting], ["camera", "webcam", "selfie", "video"]),
        page("audio", "Audio", "speaker.wave.2", .page("audio"), [media], ["sound", "speakers", "speaker", "microphone", "mic", "output", "input", "headphones", "mute", "volume", "switch output", "switch input", "audio devices"]),
        page("pointerTools", "Pointer tools", "cursorarrow.rays", .page("pointerTools"), [input], ["cursor wrap", "auto hide", "find my pointer", "mouse jump"]),
        page("alwaysOnTop", "Always On Top", "pin", .page("alwaysOnTop"), [desktop], ["pin a window", "float", "picture in picture"]),
        page("zoomDraw", "Zoom and Draw", "plus.magnifyingglass", .page("zoomDraw"), [presenting], ["zoomit", "annotate", "magnify", "pen", "break timer"]),
        page("teleprompter", "Teleprompter", "text.alignleft", .page("teleprompter"), [presenting], ["autocue", "script", "prompter", "speaker notes", "read a talk", "cue"]),
        page("talkTimer", "Talk Timer", "stopwatch", .page("talkTimer"), [presenting], ["talk timer", "countdown", "pacing", "haptic", "spotlight 2", "mx master 4", "overtime"]),
        page("deskKvm", "Desk KVM", "display.2", .page("deskKvm"), [media], ["kvm", "ddc", "ddcci", "monitor", "brightness", "contrast", "input", "hdmi", "displayport", "usb-c", "easy-switch", "switch computer"]),
        page("scenes", "Scenes", "sparkles", .page("scenes"), [presenting], ["scene", "go live", "recording", "focus", "preset", "bundle"]),
        page("workspaces", "Workspaces", "rectangle.3.group", .page("workspaces"), [desktop], ["windows", "layout", "arrange", "apps", "capture"]),
        // The other groups
        page("pointer", "Pointer Speed", "cursorarrow.motionlines", .page("pointer"), [input], ["dpi", "cpi", "slow pointer", "sniper", "sensitivity"]),
        page("wheel", "Wheel & Scrolling", "arrow.up.and.down.circle", .page("wheel"), [input], ["scroll", "natural", "smooth scrolling", "ball scroll"]),
        page("macros", "Macros", "list.bullet.rectangle", .page("macros"), [input], ["record", "steps", "keys and clicks", "automate"]),
        page("keyboard", "Keyboard", "keyboard.badge.ellipsis", .page("keyboard"), [input], ["hyper key", "hyper", "caps lock", "remap a key", "modifier keys", "command option control shift"]),
        page("keyTester", "Key Tester", "keyboard.badge.eye", .page("keyTester"), [input], ["test keys", "chatter", "bounce", "repeat speed"]),
        page("typingTest", "Typing Test", "text.cursor", .page("typingTest"), [input], ["words per minute", "wpm", "accuracy", "speed typing"]),
        page("automation", "Automation", "bolt.horizontal", .page("automation"), [perch], ["stream deck", "shortcuts", "scripts", "links", "perch tool"]),
        page("backup", "Backup & Sync", "arrow.triangle.2.circlepath", .page("backup"), [perch], ["restore", "icloud", "webdav", "keep macs in step"]),
        page("perchSettings", "Perch Settings", "gearshape", .page("perchSettings"), [perch], ["permissions", "appearance", "dock", "login", "font", "preferences"]),
    ]

    // MARK: Settings

    /// A setting. `anchor` is the row to scroll to when it is not the setting's own id: a row that only shows while its switch is on (the circle
    /// size under "Find my pointer") sends you to the switch, with the row just under it.
    private static func setting(_ id: String, _ title: String, _ symbol: String, _ destination: SearchDestination, _ crumb: [String], _ words: [String] = [], anchor: String? = nil) -> SearchEntry {
        SearchEntry(id: "setting:\(id)", title: title, keywords: words, breadcrumb: crumb, destination: destination, anchor: anchor ?? id, kind: .setting, symbol: symbol)
    }

    private static let fx = [presenting, "Effects", "Cursor ring"]

    /// About seventy of the settings people look for. The id is the anchor on the page.
    public static let settings: [SearchEntry] = [
        // The cursor ring
        setting("ring.always-on", "Cursor ring always on", "circle.dashed", .page("effects"), fx, ["show the ring around the pointer", "circle", "highlight"]),
        setting("ring.size", "Cursor ring size", "circle.dashed", .page("effects"), fx, ["diameter", "bigger", "smaller", "ring", "presets", "tiny", "small", "regular", "medium", "large", "extra large"]),
        setting("ring.thickness", "Cursor ring border weight", "circle.dashed", .page("effects"), fx, ["line", "thickness", "width", "ring", "presets", "thin", "bold", "heavy"]),
        setting("ring.glow", "Cursor ring glow", "circle.dashed", .page("effects"), fx, ["shine", "halo", "ring", "presets", "none", "decent", "shiny", "cyberpunk"]),
        setting("ring.colour", "Cursor ring colour", "paintpalette", .page("effects"), fx, ["color", "accent", "ring"]),
        setting("ring.clicks", "Cursor ring clicks", "circle.dashed", .page("effects"), fx, ["shrink", "grow", "ripple", "tilt", "press", "ring"]),
        setting("ring.hide", "Hide the cursor ring when idle", "circle.dashed", .page("effects"), fx, ["rests", "attention", "pulse", "ring"]),
        setting("ring.magnifier", "Cursor ring magnifier", "plus.magnifyingglass", .page("effects"), fx, ["hold a key to magnify", "lens", "zoom", "zoom presets"]),
        setting("ring.lens-size", "Cursor ring magnifier lens size", "plus.magnifyingglass", .page("effects"), [presenting, "Effects", "Cursor ring", "Magnifier"], ["lens size", "diameter", "bigger lens", "smaller lens", "presets", "small", "medium", "large"], anchor: "ring.magnifier"),
        setting("effects.spotlight", "Spotlight effect", "flashlight.on.fill", .page("effects"), [presenting, "Effects"], ["dim around the pointer", "vignette", "button effect"]),
        setting("effects.magnifier", "Magnifier effect", "plus.magnifyingglass", .page("effects"), [presenting, "Effects"], ["lens", "zoom", "magnify", "button effect"]),
        setting("magnifier.magnification", "Magnifier zoom level", "plus.magnifyingglass", .page("effects"), [presenting, "Effects", "Magnifier"], ["magnification", "2x", "zoom", "lens"]),
        setting("magnifier.size", "Magnifier lens size", "plus.magnifyingglass", .page("effects"), [presenting, "Effects", "Magnifier"], ["lens size", "diameter", "bigger lens", "smaller lens", "share of the screen height"]),
        setting("magnifier.live", "Magnifier live view", "plus.magnifyingglass", .page("effects"), [presenting, "Effects", "Magnifier"], ["update as the screen changes", "frame rate", "fps", "frozen snapshot", "lens"]),
        setting("magnifier.cursor", "Show the pointer inside the lens", "plus.magnifyingglass", .page("effects"), [presenting, "Effects", "Magnifier"], ["cursor in the magnifier", "pointer in the lens", "magnified pointer", "lens"], anchor: "magnifier.live"),
        // Keep Awake
        setting("awake.toggle", "Keep the Mac awake", "cup.and.saucer", .page("keepAwake"), [desktop, "Keep Awake"], ["sleep", "caffeinate", "on or off"]),
        setting("awake.schedules", "Keep Awake schedules", "calendar", .page("keepAwake"), [desktop, "Keep Awake"], ["weekdays", "working hours", "timetable"]),
        setting("awake.duration", "Keep Awake default time", "timer", .page("keepAwake"), [desktop, "Keep Awake"], ["for how long", "until turned off"]),
        setting("awake.screensaver", "Allow the screen saver during Keep Awake", "cup.and.saucer", .page("keepAwake"), [desktop, "Keep Awake"], ["display sleep", "screen saver"]),
        setting("awake.battery", "Turn Keep Awake off on low battery", "battery.25", .page("keepAwake"), [desktop, "Keep Awake"], ["low power"]),
        // Keyboard
        setting("hyper.enabled", "Use a Hyper key", "keyboard.badge.ellipsis", .page("keyboard"), [input, "Keyboard"], ["hyper", "caps lock", "caps lock as hyper", "command option control shift", "karabiner", "remap caps lock", "modifier"]),
        setting("hyper.key", "Which key is the Hyper key", "keyboard.badge.ellipsis", .page("keyboard"), [input, "Keyboard"], ["caps lock", "right command", "right option", "right control", "right shift", "another key", "hyper"]),
        setting("hyper.tap", "Hyper key tapped on its own", "keyboard.badge.ellipsis", .page("keyboard"), [input, "Keyboard"], ["escape", "tap", "caps lock escape", "hyper"]),
        // Audio
        setting("audio.enabled", "Show Output and Input in the menu bar", "speaker.wave.2", .page("audio"), [media, "Audio"], ["audio switcher", "sound menu", "speakers", "microphone", "on or off", "audio.enabled"]),
        setting("audio.keepMuted", "Keep muted devices muted", "speaker.slash", .page("audio"), [media, "Audio"], ["mute", "persistent mute", "stay muted", "unmute", "re-mute", "headphones unplugged", "audio.keepMuted"]),
        setting("audio.micPill", "Push-to-talk and the mic pill", "mic", .page("audio"), [media, "Audio"], ["push to talk", "push to mute", "mute", "cough"]),
        setting("audio.show", "Show a device in the menu", "list.bullet", .page("audio"), [media, "Audio"], ["show in menu", "hide a device", "hide zoom", "virtual device", "output list", "input list", "audio.hiddenDevices"]),
        // Hide Desktop and Focus Dim
        setting("desktop.hide", "Hide the desktop icons", "rectangle.dashed", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["clean desktop", "wallpaper"]),
        setting("desktop.restore", "Turn Hide Desktop and Focus Dim back on at start", "rectangle.dashed", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["remember", "restart", "restore"]),
        setting("dim.toggle", "Focus Dim", "moon", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["dim everything but the active window", "spotlight a window"]),
        setting("dim.strength", "Focus Dim: how dark", "moon", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["strength", "dimming", "darkness"]),
        setting("dim.mode", "Focus Dim: what stays bright", "moon", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["active window", "all windows"]),
        setting("dim.style", "Focus Dim: what it does to the rest", "moon", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["dim", "blur", "dim and blur", "frosted", "soften", "blurry", "style"]),
        setting("dim.blur", "Focus Dim: blur amount", "moon", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], ["blur", "blur radius", "soft shapes", "frosted", "how blurry"], anchor: "dim.style"),
        // Workspaces: what an app's More menu holds
        setting("workspace.window-title", "Workspace app: only a window with a title", "rectangle.3.group", .page("workspaces"), [desktop, "Workspaces", "An app's More menu"], ["any window of the app", "window title", "title contains", "match a window", "which window"], anchor: "workspace.window-title"),
        setting("workspace.minimise", "Workspace app: minimise it after placing", "rectangle.3.group", .page("workspaces"), [desktop, "Workspaces", "An app's More menu"], ["minimize", "hide after placing", "tuck away", "dock"], anchor: "workspace.window-title"),
        // Mirror
        setting("mirror.toggle", "Show the Mirror", "person.crop.circle", .page("mirror"), [presenting, "Mirror"], ["camera", "webcam", "selfie"]),
        setting("mirror.camera", "Mirror camera", "camera", .page("mirror"), [presenting, "Mirror"], ["webcam", "which camera", "continuity"]),
        setting("mirror.flip", "Flip the Mirror like a mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right", .page("mirror"), [presenting, "Mirror"], ["reverse", "selfie"]),
        setting("mirror.quality", "Mirror picture quality", "video", .page("mirror"), [presenting, "Mirror"], ["resolution", "frame rate", "fps", "720p", "1080p"]),
        setting("mirror.shape", "Mirror shape and size", "square.on.circle", .page("mirror"), [presenting, "Mirror"], ["circle", "squircle", "diamond", "border", "proportions"]),
        setting("mirror.position", "Mirror position", "rectangle.inset.bottomtrailing.filled", .page("mirror"), [presenting, "Mirror"], ["corner", "where", "screen"]),
        // Pointer tools
        setting("wrap.toggle", "Cursor Wrap", "arrow.left.arrow.right", .page("pointerTools"), [input, "Pointer tools"], ["wrap the pointer around the edges", "edge of the screen"]),
        setting("autohide.toggle", "Auto Hide Cursor", "eye.slash", .page("pointerTools"), [input, "Pointer tools"], ["hide the pointer when it is not moving", "idle", "typing"]),
        setting("autohide.delay", "Auto Hide delay", "timer", .page("pointerTools"), [input, "Pointer tools"], ["hide after", "seconds"], anchor: "autohide.toggle"),
        setting("find.toggle", "Find my pointer", "flashlight.on.fill", .page("pointerTools"), [input, "Pointer tools"], ["spotlight", "double tap", "shine on the pointer", "locate the cursor", "lost the pointer"]),
        setting("find.size", "Find my pointer circle size", "flashlight.on.fill", .page("pointerTools"), [input, "Pointer tools", "Find my pointer"], ["spotlight radius", "bigger circle"], anchor: "find.toggle"),
        setting("find.dark", "Find my pointer: how dark", "flashlight.on.fill", .page("pointerTools"), [input, "Pointer tools", "Find my pointer"], ["spotlight dim", "darkness"], anchor: "find.toggle"),
        setting("jump.toggle", "Mouse Jump", "rectangle.on.rectangle", .page("pointerTools"), [input, "Pointer tools"], ["jump the pointer between displays", "map of displays", "multiple monitors"]),
        // Always On Top
        setting("pin.shortcut", "Always On Top shortcut", "pin", .page("alwaysOnTop"), [desktop, "Always On Top"], ["hotkey", "pin the front window"]),
        setting("pin.opacity", "Always On Top opacity", "pin", .page("alwaysOnTop"), [desktop, "Always On Top"], ["transparency", "see through"]),
        // Zoom and Draw
        setting("zoom.shortcuts", "Zoom, Draw and break timer shortcuts", "plus.magnifyingglass", .page("zoomDraw"), [presenting, "Zoom and Draw"], ["hotkey", "keys"]),
        setting("zoom.start", "Zoom start level", "plus.magnifyingglass", .page("zoomDraw"), [presenting, "Zoom and Draw", "Zoom"], ["magnification", "start at"]),
        setting("cover.boxes", "Cover boxes and privacy curtain", "eye.slash", .page("zoomDraw"), [presenting, "Zoom and Draw", "Screen share covers"], ["redact", "hide", "blur", "privacy", "curtain", "screen share"]),
        setting("draw.live", "Live draw and laser ink", "pencil.tip", .page("zoomDraw"), [presenting, "Zoom and Draw", "Live draw"], ["annotate", "laser", "step stamps", "click through"]),
        setting("draw.colour", "Pen colour", "pencil.tip", .page("zoomDraw"), [presenting, "Zoom and Draw", "Draw"], ["color", "ink"]),
        setting("draw.width", "Pen width", "pencil.tip", .page("zoomDraw"), [presenting, "Zoom and Draw", "Draw"], ["thickness", "ink", "stroke"]),
        setting("break.length", "Break timer length", "timer", .page("zoomDraw"), [presenting, "Zoom and Draw", "Break timer"], ["minutes", "countdown", "pomodoro"]),
        // Teleprompter
        setting("teleprompter.mode", "Teleprompter mode", "text.alignleft", .page("teleprompter"), [presenting, "Teleprompter"], ["manual", "pace", "voice", "scroll", "follow my voice"]),
        setting("teleprompter.pace", "Teleprompter pace", "text.alignleft", .page("teleprompter"), [presenting, "Teleprompter"], ["words a minute", "wpm", "speed", "scroll speed", "finish in"]),
        setting("teleprompter.clicker", "Teleprompter clicker step", "text.alignleft", .page("teleprompter"), [presenting, "Teleprompter"], ["presenter remote", "a sentence", "a paragraph", "next line"]),
        setting("teleprompter.look", "Teleprompter text size and colours", "textformat.size", .page("teleprompter"), [presenting, "Teleprompter", "Appearance"], ["font size", "opacity", "line spacing", "margins", "mirror", "colour"]),
        setting("teleprompter.capture", "Hide the teleprompter from screen sharing", "eye.slash", .page("teleprompter"), [presenting, "Teleprompter", "Privacy"], ["zoom share", "recording", "exclude from capture", "screen share"]),
        setting("teleprompter.voice", "Teleprompter Voice mode", "mic", .page("teleprompter"), [presenting, "Teleprompter", "Voice mode"], ["speech model", "microphone", "whisper", "follow my voice"]),
        setting("teleprompter.shortcuts", "Teleprompter shortcuts", "keyboard", .page("teleprompter"), [presenting, "Teleprompter", "Keyboard shortcuts"], ["hotkey", "keys", "play pause"]),
        // Talk Timer
        setting("talk-timer.duration", "Talk Timer duration", "stopwatch", .page("talkTimer"), [presenting, "Talk Timer"], ["minutes", "preset", "length", "countdown", "default time"]),
        setting("talk-timer.haptics", "Talk Timer haptic pacing cues", "hand.tap", .page("talkTimer"), [presenting, "Talk Timer"], ["vibration", "halfway", "warning", "overtime", "waveform", "spotlight 2", "mx master 4"]),
        setting("talk-timer.capture", "Hide the talk timer pill from screen sharing", "eye.slash", .page("talkTimer"), [presenting, "Talk Timer"], ["pill", "exclude from capture", "zoom share", "recording", "position", "opacity"]),
        setting("talk-timer.teleprompter", "Sync Talk Timer with Teleprompter", "text.alignleft", .page("talkTimer"), [presenting, "Talk Timer"], ["teleprompter", "autocue", "play pause", "linked"]),
        // Desk KVM
        setting("desk-kvm.monitors", "Desk KVM monitors", "display", .page("deskKvm"), [media, "Desk KVM"], ["brightness", "contrast", "ddc", "external display", "refresh", "monitor"]),
        setting("desk-kvm.input", "Desk KVM monitor input source", "display.2", .page("deskKvm"), [media, "Desk KVM"], ["hdmi", "displayport", "usb-c", "input", "switch input", "ddc", "vcp"]),
        setting("desk-kvm.host-switch", "Desk KVM Easy-Switch host switching", "rectangle.connected.to.line.below", .page("deskKvm"), [media, "Desk KVM"], ["easy-switch", "channel", "logitech", "mx master", "opt in", "switch computer"]),
        setting("desk-kvm.presets", "Desk KVM presets", "display.2", .page("deskKvm"), [media, "Desk KVM"], ["switch to mac", "switch to pc", "desk preset", "one click", "bright day", "evening"]),
        // Keystrokes
        setting("keys.enabled", "Keystrokes on or off", "keyboard", .page("keystrokes"), [presenting, "Keystrokes"], ["key caps", "sounds"]),
        setting("keys.show", "Show the keys on screen", "keyboard", .page("keystrokes"), [presenting, "Keystrokes", "Key caps"], ["key caps", "display keys"]),
        setting("keys.style", "Key cap style", "keyboard", .page("keystrokes"), [presenting, "Keystrokes", "Key caps"], ["glass", "flat", "retro", "look"], anchor: "keys.show"),
        setting("keys.size", "Key cap size", "keyboard", .page("keystrokes"), [presenting, "Keystrokes", "Key caps"], ["bigger", "smaller", "text size"], anchor: "keys.show"),
        setting("keys.position", "Key cap position", "keyboard", .page("keystrokes"), [presenting, "Keystrokes", "Key caps"], ["corner", "where"], anchor: "keys.show"),
        setting("keys.sound", "Play keyboard sounds", "speaker.wave.2", .page("keystrokes"), [presenting, "Keystrokes", "Keyboard sounds"], ["click", "clacky", "typewriter", "audio"]),
        setting("keys.volume", "Keyboard sound volume", "speaker.wave.2", .page("keystrokes"), [presenting, "Keystrokes", "Keyboard sounds"], ["loudness", "quieter"], anchor: "keys.sound"),
        setting("keys.bell", "Typewriter bell on Return", "bell", .page("keystrokes"), [presenting, "Keystrokes", "Keyboard sounds"], ["ding", "return key"], anchor: "keys.sound"),
        // The other groups
        setting("pointer.slow", "Slow pointer speed", "cursorarrow.motionlines", .page("pointer"), [input, "Pointer Speed"], ["dpi", "cpi", "sensitivity", "sniper", "precision", "pointer speed"]),
        setting("wheel.direction", "Wheel direction", "arrow.up.and.down.circle", .page("wheel"), [input, "Wheel & Scrolling"], ["natural", "reverse", "invert", "scroll direction", "traditional"]),
        setting("wheel.smooth", "Smooth scrolling", "arrow.up.and.down.circle", .page("wheel"), [input, "Wheel & Scrolling"], ["glide", "inertia", "acceleration"]),
        setting("momentum.scroll", "Inertia scrolling", "arrow.up.and.down.circle", .page("wheel"), [input, "Wheel & Scrolling", "Inertia scrolling"], ["momentum", "inertia", "coast", "flywheel", "glide", "keep scrolling", "trackball", "free spin", "flick", "trackpad"]),
        setting("wheel.ball", "Ball scroll speed", "arrow.up.and.down.circle", .page("wheel"), [input, "Wheel & Scrolling", "Scroll mode"], ["trackball scroll", "scroll mode", "speed"]),
        setting("wheel.invert", "Invert the ball's scroll direction", "arrow.up.and.down.circle", .page("wheel"), [input, "Wheel & Scrolling", "Scroll mode"], ["reverse", "vertical", "natural"]),
        setting("automation.allow", "Allow automation", "bolt.horizontal", .page("automation"), [perch, "Automation"], ["control server", "stream deck", "shortcuts", "perch tool"]),
        setting("automation.links", "Allow perch:// links", "link", .page("automation"), [perch, "Automation"], ["url scheme", "links"], anchor: "automation.allow"),
        setting("automation.links-any", "Let links run any command", "link", .page("automation"), [perch, "Automation", "Links"], ["button actions", "macros", "guarded commands", "perch links", "safe commands"]),
        setting("automation.tool", "Make perch available in Terminal", "bolt.horizontal", .page("automation"), [perch, "Automation", "The perch tool"], ["command line", "cli", "path", "local bin", "install the perch tool", "shell"]),
        setting("automation.shortcuts", "Apple Shortcuts", "bolt.horizontal", .page("automation"), [perch, "Automation", "Apple Shortcuts"], ["shortcuts app", "siri", "run shell script", "automate", "workflow"]),
        setting("automation.token", "Make a new automation token", "key", .page("automation"), [perch, "Automation", "Connection"], ["token", "copy token", "secret", "new token", "port", "stream deck"]),
        setting("backup.auto", "Back up automatically", "externaldrive", .page("backup"), [perch, "Backup & Sync"], ["daily", "keep backups", "copy"]),
        setting("backup.macros", "Include keyboard macros in Perch backups", "externaldrive", .page("backup"), [perch, "Backup & Sync"], ["keyboard macros", "passphrase", "sealed", "encrypted", "password", "macros in a backup"]),
        setting("sync.toggle", "Sync this Mac", "arrow.triangle.2.circlepath", .page("backup"), [perch, "Backup & Sync"], ["webdav", "other macs", "keep in step"]),
        // Perch Settings
        setting("settings.permissions", "Permissions", "lock.shield", .page("perchSettings"), [perch, "Perch Settings"], ["accessibility", "input monitoring", "screen recording", "privacy"]),
        setting("settings.appearance", "Appearance: light or dark", "circle.lefthalf.filled", .page("perchSettings"), [perch, "Perch Settings"], ["dark mode", "light mode", "theme", "system"]),
        setting("settings.menubar", "Menu bar icon", "menubar.rectangle", .page("perchSettings"), [perch, "Perch Settings"], ["status item", "bird", "tray icon", "icon picture", "bird on mouse", "colour bird", "mouse", "trackball", "keyboard", "keep awake mark"]),
        setting("settings.dock", "Show Perch in the Dock", "dock.rectangle", .page("perchSettings"), [perch, "Perch Settings"], ["dock icon"]),
        setting("settings.colour", "Colour theme", "paintpalette", .page("perchSettings"), [perch, "Perch Settings"], ["accent", "accent colour", "seed colour", "colour scheme", "perch green", "system accent", "violet", "ocean", "amber", "rose", "material"]),
        setting("settings.palette", "Palette style: vivid or soft", "circle.lefthalf.striped.horizontal", .page("perchSettings"), [perch, "Perch Settings"], ["vivid", "soft", "muted", "calm", "bold", "colourful", "tonal spot", "palette", "less colour", "material"]),
        setting("settings.font", "Interface font", "textformat", .page("perchSettings"), [perch, "Perch Settings"], ["typeface", "text", "san francisco", "roboto", "material"]),
        setting("settings.login", "Open Perch at login", "power", .page("perchSettings"), [perch, "Perch Settings"], ["startup", "launch at login", "start with the mac"]),
        setting("settings.haptic", "Haptic feedback", "hand.tap", .page("perchSettings"), [perch, "Perch Settings"], ["vibration", "buzz", "trackpad tap", "snap"]),
        setting("settings.config", "Configuration file", "doc.text", .page("perchSettings"), [perch, "Perch Settings"], ["json", "open in editor", "show in finder", "settings file"]),
        setting("settings.updates", "Check for Updates", "arrow.triangle.2.circlepath", .page("perchSettings"), [perch, "Perch Settings"], ["update", "upgrade", "new version", "latest"]),
        setting("settings.reset", "Reset everything to defaults", "arrow.counterclockwise", .page("perchSettings"), [perch, "Perch Settings"], ["reset everything", "factory reset", "start again", "clear all settings", "default settings", "wipe"]),
        // Typing Test
        setting("typing.keyboard", "Typing Test: show the on-screen keyboard", "keyboard", .page("typingTest"), [input, "Typing Test"], ["show keyboard", "next key lit", "missed keys", "touch typing", "key guide"]),
        // A device's own settings
        setting("momentum.cursor", "Cursor coast", "hand.tap", .device("trackpad", page: "trackpad"), [devices, "Trackpad", "Coast"], ["momentum", "inertia", "coast", "flywheel", "glide", "trackball", "pointer keeps moving", "flick"], anchor: "momentum.cursor"),
        setting("device.dpi", "Pointer resolution (DPI or CPI)", "computermouse", .hub("devices"), [devices, "a mouse's Settings page"], ["dpi", "cpi", "sensitivity", "pointer speed", "resolution", "stages"]),
        setting("device.scroll-force", "Scroll force (ratchet strength)", "computermouse", .hub("devices"), [devices, "a mouse's Settings page"], ["torque", "ratchet strength", "wheel resistance", "how hard the wheel clicks", "mx master 4", "device.scrollForce"]),
        setting("device.haptic-power-save", "Haptics battery saving", "battery.25percent", .hub("devices"), [devices, "a mouse's Settings page"], ["battery saver", "turn haptics off", "low battery", "power saving", "haptic feedback", "device.hapticPowerSave"]),
        setting("device.panel-press", "Haptic panel press force", "hand.tap", .hub("devices"), [devices, "a mouse's Settings page"], ["force", "click pressure", "how hard to press", "light", "medium", "hard", "firm", "sense panel", "device.panelPress"]),
        setting("device.easy-switch", "Easy-Switch channels", "rectangle.connected.to.line.below", .hub("devices"), [devices, "a mouse's Settings page"], ["channel", "host", "paired computers", "bolt", "bluetooth", "switch computer"]),
        // An action, not a setting (no automation key): the editor a control's Buttons page shows once it is set to the Actions Ring.
        setting("device.actions-ring", "Actions Ring", "circle.circle", .hub("devices"), [devices, "a mouse's Buttons page"], ["ring", "radial", "marking menu", "actions ring", "wheel menu", "hold", "radial menu", "pie menu", "slots"]),
        setting("device.app-profiles", "Per-app buttons (app profiles)", "app.dashed", .hub("devices"), [devices, "a mouse's Buttons page"], ["per app", "profile", "different buttons in one app", "add app", "remove profile", "in app", "all apps"]),
        setting("device.firmware", "Keyboard firmware", "cpu", .hub("devices"), [devices, "a keyboard's Firmware page"], ["firmware version", "update", "flash", "bootloader", "dfu", "keychron", "qmk", "vial"]),
        setting("device.heatmap", "Key use heat map", "waveform.path.ecg", .hub("devices"), [devices, "a keyboard's Health page"], ["busiest keys", "most pressed", "key counts", "orange", "typing statistics", "heatmap"]),
        setting("device.never-pressed", "Keys never pressed", "waveform.path.ecg", .hub("devices"), [devices, "a keyboard's Health page"], ["unused keys", "never used", "not pressed", "dead keys", "health"]),
        setting("device.card-picture", "Keyboard card picture", "photo", .hub("devices"), [devices, "a keyboard's Keys page"], ["photo of the keyboard", "home card", "choose photo", "use the drawing", "picture"]),
        setting("device.native-bytes", "Native key action: bytes in hex", "keyboard", .hub("devices"), [devices, "a keyboard's Keys page", "Native actions"], ["raw bytes", "hex", "firmware bytes", "rmk", "ergohaven", "velvet", "custom action", "postcard"]),
    ]

    /// The one place a device's own page can be reached from a name: `DevicePage` raw values, for the entries the app builds per device.
    public static let devicePageSymbols: [String: String] = [
        "settings": "slider.horizontal.3", "buttons": "computermouse", "effects": "sparkles", "keys": "keyboard", "macros": "record.circle",
        "menus": "lightbulb", "vialSettings": "gearshape.2", "dynamicEntries": "square.stack.3d.up", "vialAdvanced": "slider.horizontal.below.rectangle",
        "keyTester": "keyboard.badge.eye", "history": "clock.arrow.circlepath", "trackpad": "hand.tap", "health": "waveform.path.ecg", "firmware": "cpu",
    ]

    /// Every fixed entry: pages, then settings.
    public static var all: [SearchEntry] { pages + enrichedSettings }

    // MARK: Automation settings

    /// Where each setting automation can read and change lives, so the generated entries open the right page. A setting not listed here is skipped.
    public static let automationSettingPlaces: [String: (title: String, destination: SearchDestination, crumb: [String], anchor: String?)] = [
        "device.scrollForce": ("Scroll force (ratchet strength)", .hub("devices"), [devices, "a mouse's Settings page"], "device.scroll-force"),
        "device.hapticPowerSave": ("Haptics battery saving", .hub("devices"), [devices, "a mouse's Settings page"], "device.haptic-power-save"),
        "device.panelPress": ("Haptic panel press force", .hub("devices"), [devices, "a mouse's Settings page"], "device.panel-press"),
        "scroll.direction": ("Wheel direction", .page("wheel"), [input, "Wheel & Scrolling"], "wheel.direction"),
        "scroll.smooth": ("Smooth scrolling", .page("wheel"), [input, "Wheel & Scrolling"], "wheel.smooth"),
        "pointer.slowFactor": ("Slow pointer speed", .page("pointer"), [input, "Pointer Speed"], "pointer.slow"),
        "keep-awake.allowScreenSaver": ("Allow the screen saver during Keep Awake", .page("keepAwake"), [desktop, "Keep Awake"], "awake.screensaver"),
        "focus-dim.mode": ("Focus Dim: what stays bright", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], "dim.mode"),
        "focus-dim.strength": ("Focus Dim: how dark", .page("desktop"), [desktop, "Hide Desktop and Focus Dim"], "dim.strength"),
        "keystrokes.showKeys": ("Show the keys on screen", .page("keystrokes"), [presenting, "Keystrokes"], "keys.show"),
        "keystrokes.sound": ("Play keyboard sounds", .page("keystrokes"), [presenting, "Keystrokes"], "keys.sound"),
        "keystrokes.volume": ("Keyboard sound volume", .page("keystrokes"), [presenting, "Keystrokes"], "keys.volume"),
        "keystrokes.returnBell": ("Typewriter bell on Return", .page("keystrokes"), [presenting, "Keystrokes"], "keys.bell"),
    ]

    /// Commands that are safe to run straight from the palette: harmless ones, so choosing one just does it. Reading and changing a setting by key is
    /// for scripts, so those two are left out (the settings themselves are found as settings), as are the teleprompter commands that need an argument.
    public static func runnableCommands() -> [AutomationCommandInfo] {
        Automation.commands.filter { $0.safety == .safe && !["setting.get", "setting.set", "teleprompter.speed", "teleprompter.jump", "teleprompter.open", "talk-timer.adjust", "desk-kvm.brightness", "desk-kvm.contrast", "audio.list"].contains($0.id) }
    }

    /// The command entries: what the automation commands are called on the Automation page, found by what they do.
    public static func commandEntries() -> [SearchEntry] {
        runnableCommands().map { c in
            SearchEntry(id: "command:\(c.id)", title: c.title, keywords: [c.summary, c.id.replacingOccurrences(of: ".", with: " ")],
                        breadcrumb: [], destination: .command(c.id, args: [:]), kind: .command, symbol: symbol(forCommand: c.id), detail: c.summary)
        }
    }

    static func symbol(forCommand id: String) -> String {
        let feature = id.split(separator: ".").first.map(String.init) ?? id
        switch feature {
        case "keep-awake": return "cup.and.saucer"
        case "focus-dim": return "moon"
        case "hide-desktop": return "rectangle.dashed"
        case "mirror": return "person.crop.circle"
        case "keystrokes", "key-caps": return "keyboard"
        case "key-sound": return "speaker.wave.2"
        case "cursor-ring": return "circle.dashed"
        case "cursor-wrap": return "arrow.left.arrow.right"
        case "auto-hide-cursor": return "eye.slash"
        case "spotlight": return "flashlight.on.fill"
        case "always-on-top": return "pin"
        case "mouse-jump": return "rectangle.on.rectangle"
        case "zoom": return "plus.magnifyingglass"
        case "draw": return "pencil.tip"
        case "break": return "timer"
        case "teleprompter": return "text.alignleft"
        case "talk-timer": return "stopwatch"
        case "desk-kvm": return "display.2"
        case "scene": return "sparkles"
        case "perch": return "pause.circle"
        default: return "bolt"
        }
    }

    /// An entry for each saved scene: one to toggle it, one to open it on the Scenes page.
    public static func sceneEntries(_ scenes: [PerchScene]) -> [SearchEntry] {
        scenes.flatMap { s -> [SearchEntry] in
            [SearchEntry(id: "scene.toggle:\(s.id)", title: "Toggle \(s.name)", keywords: ["scene", "switch", "preset", s.name],
                         breadcrumb: [presenting, "Scenes"], destination: .command("scene.toggle", args: ["id": s.id]), kind: .command, symbol: s.safeIcon),
             SearchEntry(id: "scene:\(s.id)", title: s.name, keywords: ["scene", "edit", "preset"],
                         breadcrumb: [presenting, "Scenes"], destination: .page("scenes"), anchor: "scene:\(s.id)", kind: .workspace, symbol: s.safeIcon)]
        }
    }

    /// An entry for each saved Desk KVM preset: one to run it, one to open it on the Desk KVM page.
    public static func deskKvmEntries(_ presets: [DeskKvmPreset]) -> [SearchEntry] {
        presets.flatMap { p -> [SearchEntry] in
            [SearchEntry(id: "desk-kvm.preset:\(p.id)", title: "Run \(p.name)", keywords: ["desk kvm", "kvm", "monitor", "preset", p.name],
                         breadcrumb: [media, "Desk KVM"], destination: .command("desk-kvm.preset", args: ["id": p.id]), kind: .command, symbol: p.safeIcon),
             SearchEntry(id: "desk-kvm:\(p.id)", title: p.name, keywords: ["desk kvm", "kvm", "edit", "preset"],
                         breadcrumb: [media, "Desk KVM"], destination: .page("deskKvm"), anchor: "desk-kvm:\(p.id)", kind: .workspace, symbol: p.safeIcon)]
        }
    }

    /// An entry for each saved workspace: one to run it, one to open it on the Workspaces page.
    public static func workspaceEntries(_ workspaces: [Workspace]) -> [SearchEntry] {
        workspaces.flatMap { w -> [SearchEntry] in
            [SearchEntry(id: "workspace.run:\(w.id)", title: "Run \(w.name)", keywords: ["workspace", "open apps", "arrange windows", w.name],
                         breadcrumb: [desktop, "Workspaces"], destination: .command("workspace.run", args: ["id": w.id]), kind: .workspace, symbol: "play.rectangle"),
             SearchEntry(id: "workspace:\(w.id)", title: w.name, keywords: ["workspace", "edit", "apps"],
                         breadcrumb: [desktop, "Workspaces"], destination: .page("workspaces"), anchor: "workspace:\(w.id)", kind: .workspace, symbol: "rectangle.3.group")]
        }
    }

    /// The settings, each also found by the key automation knows it by (`focus-dim.strength`) and by what the settings table says it does.
    public static let enrichedSettings: [SearchEntry] = {
        var bySetting: [String: [String]] = [:]
        for s in Automation.settings {
            guard let place = automationSettingPlaces[s.key], let id = place.anchor else { continue }
            bySetting["setting:" + id, default: []] += [s.key, s.summary]
        }
        return settings.map { e in
            var copy = e
            if let extra = bySetting[e.id] { copy.keywords += extra }
            return copy
        }
    }()
}
