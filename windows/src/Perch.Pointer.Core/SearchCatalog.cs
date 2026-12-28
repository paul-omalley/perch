using Perch.Core.Search;

namespace Perch.Pointer.Core;

// The hand-kept part of what Search can find: every page, and the settings people look for most. What exists right now (workspaces, devices,
// the automation commands) is added by the app. A setting's Anchor is the id of its row on the page: the page scrolls to it and lights it up.
// A port of the Mac's SearchCatalog.swift. The ids are the Mac's exactly (so recents, and any shared talk about a setting, mean the same on both);
// the entries that only exist on the Mac (permissions, the Dock, the menu bar icon, the interface font, haptic feedback) are left out, and words
// that name the Mac ("the Mac awake", "other Macs") say PC. The destinations are plain names; WindowsPageIds says which Windows page each opens.

public static class SearchCatalog
{
    // The names pages go by in a breadcrumb.
    public const string Presenting = "Presenting", Input = "Mouse & keyboard", Desktop = "Desktop & windows", Media = "Sound & displays", Perch = "Perch",
        Devices = "Your devices";

    /// <summary>A page of Perch's own.</summary>
    private static SearchEntry Page(string id, string title, string symbol, SearchDestination destination, string[] crumb, params string[] words) =>
        new($"page:{id}", title, words, crumb, destination, null, SearchEntryKind.Page, symbol);

    public static readonly IReadOnlyList<SearchEntry> Pages = new[]
    {
        Page("home", "Home", "house", SearchDestination.Home, Array.Empty<string>(), "quick actions", "start"),
        Page("hub.presenting", "Presenting", "sparkles.rectangle.stack", SearchDestination.Hub("presenting"), Array.Empty<string>(), "tools for showing your screen", "present", "talk", "demo"),
        Page("hub.input", "Mouse & keyboard", "keyboard", SearchDestination.Hub("input"), Array.Empty<string>(), "every device", "global", "shared settings"),
        Page("hub.desktop", "Desktop & windows", "rectangle.3.group", SearchDestination.Hub("desktop"), Array.Empty<string>(), "windows", "tidy up"),
        Page("hub.media", "Sound & displays", "display.2", SearchDestination.Hub("media"), Array.Empty<string>(), "audio", "monitors"),
        Page("hub.perch", "Perch", "gearshape", SearchDestination.Hub("perch"), Array.Empty<string>(), "app settings"),
        Page("hub.devices", "Your devices", "computermouse", SearchDestination.Hub("devices"), Array.Empty<string>(), "mice", "keyboards", "trackball", "mouse"),
        // Presenting
        Page("effects", "Effects", "circle.dashed", SearchDestination.Page("effects"), new[] { Presenting }, "spotlight", "magnifier", "cursor ring", "highlight the pointer"),
        Page("keystrokes", "Keystrokes", "keyboard", SearchDestination.Page("keystrokes"), new[] { Presenting }, "key caps", "keyboard sounds", "show keys", "typing"),
        Page("keepAwake", "Keep Awake", "cup.and.saucer", SearchDestination.Page("keepAwake"), new[] { Desktop }, "stop sleep", "caffeinate", "no sleep", "awake"),
        Page("desktop", "Hide Desktop and Focus Dim", "rectangle.dashed", SearchDestination.Page("desktop"), new[] { Desktop }, "desktop icons", "dim", "focus", "hide icons"),
        Page("mirror", "Mirror", "person.crop.circle", SearchDestination.Page("mirror"), new[] { Presenting }, "camera", "webcam", "selfie", "video"),
        Page("audio", "Audio", "speaker.wave.2", SearchDestination.Page("audio"), new[] { Media }, "sound", "speakers", "speaker", "microphone", "mic", "output", "input", "headphones", "mute", "volume", "switch output", "switch input", "audio devices"),
        Page("teleprompter", "Teleprompter", "text.alignleft", SearchDestination.Page("teleprompter"), new[] { Presenting }, "autocue", "script", "prompter", "speaker notes", "read a talk", "cue"),
        Page("talkTimer", "Talk Timer", "stopwatch", SearchDestination.Page("talkTimer"), new[] { Presenting }, "talk timer", "countdown", "pacing", "haptic", "spotlight 2", "mx master 4", "overtime"),
        Page("deskKvm", "Desk KVM", "display.2", SearchDestination.Page("deskKvm"), new[] { Media }, "kvm", "ddc", "ddcci", "monitor", "brightness", "contrast", "input", "hdmi", "displayport", "usb-c", "easy-switch", "switch computer"),
        Page("pointerTools", "Pointer tools", "cursorarrow.rays", SearchDestination.Page("pointerTools"), new[] { Input }, "cursor wrap", "auto hide", "find my pointer", "mouse jump"),
        Page("alwaysOnTop", "Always On Top", "pin", SearchDestination.Page("alwaysOnTop"), new[] { Desktop }, "pin a window", "float", "picture in picture"),
        Page("zoomDraw", "Zoom and Draw", "plus.magnifyingglass", SearchDestination.Page("zoomDraw"), new[] { Presenting }, "zoomit", "annotate", "magnify", "pen", "break timer"),
        Page("scenes", "Scenes", "sparkles", SearchDestination.Page("scenes"), new[] { Presenting }, "scene", "go live", "recording", "focus", "preset", "bundle"),
        Page("workspaces", "Workspaces", "rectangle.3.group", SearchDestination.Page("workspaces"), new[] { Desktop }, "windows", "layout", "arrange", "apps", "capture"),
        // The other groups
        Page("pointer", "Pointer Speed", "cursorarrow.motionlines", SearchDestination.Page("pointer"), new[] { Input }, "dpi", "cpi", "slow pointer", "sniper", "sensitivity"),
        Page("wheel", "Wheel & Scrolling", "arrow.up.and.down.circle", SearchDestination.Page("wheel"), new[] { Input }, "scroll", "natural", "smooth scrolling", "ball scroll"),
        Page("macros", "Macros", "list.bullet.rectangle", SearchDestination.Page("macros"), new[] { Input }, "record", "steps", "keys and clicks", "automate"),
        Page("keyboard", "Keyboard", "keyboard.badge.ellipsis", SearchDestination.Page("keyboard"), new[] { Input }, "hyper key", "hyper", "caps lock", "remap a key", "modifier keys", "ctrl alt win shift"),
        Page("keyTester", "Key Tester", "keyboard.badge.eye", SearchDestination.Page("keyTester"), new[] { Input }, "test keys", "chatter", "bounce", "repeat speed"),
        Page("typingTest", "Typing Test", "text.cursor", SearchDestination.Page("typingTest"), new[] { Input }, "words per minute", "wpm", "accuracy", "speed typing"),
        Page("automation", "Automation", "bolt.horizontal", SearchDestination.Page("automation"), new[] { Perch }, "stream deck", "shortcuts", "scripts", "links", "perch tool"),
        Page("backup", "Backup & Sync", "arrow.triangle.2.circlepath", SearchDestination.Page("backup"), new[] { Perch }, "restore", "webdav", "keep pcs in step"),
        Page("perchSettings", "Perch Settings", "gearshape", SearchDestination.Page("perchSettings"), new[] { Perch }, "appearance", "login", "preferences", "general"),
    };

    /// <summary>
    /// The Windows page each page name opens: the id the page has in the settings window (see each page's <c>Id</c>). The Windows UI maps
    /// <see cref="SearchDestinationKind.Page"/> through this; a page not listed here does not exist on Windows.
    /// </summary>
    public static readonly IReadOnlyDictionary<string, string> WindowsPageIds = new Dictionary<string, string>
    {
        ["effects"] = "pointer.shared.effects", ["keystrokes"] = "pointer.shared.keystrokes", ["keepAwake"] = "pointer.shared.keepawake",
        ["desktop"] = "pointer.shared.desktop", ["mirror"] = "pointer.shared.mirror", ["audio"] = "pointer.shared.audio", ["teleprompter"] = "pointer.shared.teleprompter", ["talkTimer"] = "pointer.shared.talktimer", ["deskKvm"] = "pointer.shared.deskkvm", ["pointerTools"] = "pointer.shared.tools",
        ["alwaysOnTop"] = "pointer.shared.alwaysontop", ["zoomDraw"] = "pointer.shared.zoomdraw", ["scenes"] = "pointer.shared.scenes", ["workspaces"] = "pointer.shared.workspaces",
        ["pointer"] = "pointer.shared.speed", ["wheel"] = "pointer.shared.wheel", ["macros"] = "macros", ["keyboard"] = "pointer.shared.keyboard", ["keyTester"] = "keyboards.keytester",
        ["typingTest"] = "keyboards.typing", ["automation"] = "automation", ["backup"] = "sync.backup", ["perchSettings"] = "general",
    };

    // ---- Settings

    /// <summary>
    /// A setting. <paramref name="anchor"/> is the row to scroll to when it is not the setting's own id: a row that only shows while its switch is
    /// on (the circle size under "Find my pointer") sends you to the switch, with the row just under it.
    /// </summary>
    private static SearchEntry Setting(string id, string title, string symbol, SearchDestination destination, string[] crumb, string[]? words = null, string? anchor = null) =>
        new($"setting:{id}", title, words ?? Array.Empty<string>(), crumb, destination, anchor ?? id, SearchEntryKind.Setting, symbol);

    private static string[] W(params string[] words) => words;

    private static readonly string[] Fx = { Presenting, "Effects", "Cursor ring" };

    /// <summary>The settings people look for most. The id is the anchor on the page.</summary>
    public static readonly IReadOnlyList<SearchEntry> Settings = BuildSettings();

    private static IReadOnlyList<SearchEntry> BuildSettings()
    {
        var effects = SearchDestination.Page("effects");
        var keepAwake = SearchDestination.Page("keepAwake");
        var desktop = SearchDestination.Page("desktop");
        var mirror = SearchDestination.Page("mirror");
        var tools = SearchDestination.Page("pointerTools");
        var pin = SearchDestination.Page("alwaysOnTop");
        var zoom = SearchDestination.Page("zoomDraw");
        var workspaces = SearchDestination.Page("workspaces");
        var typing = SearchDestination.Page("typingTest");
        var devices = SearchDestination.Hub("devices");
        var keys = SearchDestination.Page("keystrokes");
        var pointer = SearchDestination.Page("pointer");
        var wheel = SearchDestination.Page("wheel");
        var automation = SearchDestination.Page("automation");
        var backup = SearchDestination.Page("backup");
        var general = SearchDestination.Page("perchSettings");
        string[] fxPage = { Presenting, "Effects" };
        string[] awake = { Desktop, "Keep Awake" };
        string[] dim = { Desktop, "Hide Desktop and Focus Dim" };
        string[] mir = { Presenting, "Mirror" };
        string[] pt = { Input, "Pointer tools" };
        string[] pinCrumb = { Desktop, "Always On Top" };
        string[] zd = { Presenting, "Zoom and Draw" };
        string[] ks = { Presenting, "Keystrokes" };
        string[] kc = { Presenting, "Keystrokes", "Key caps" };
        string[] kb = { Presenting, "Keystrokes", "Keyboard sounds" };
        string[] sharedPointer = { Input, "Pointer Speed" };
        string[] sharedWheel = { Input, "Wheel & Scrolling" };
        string[] sharedBackup = { Perch, "Backup & Sync" };
        string[] sharedPerch = { Perch, "Perch Settings" };

        return new[]
        {
            // The cursor ring
            Setting("ring.always-on", "Cursor ring always on", "circle.dashed", effects, Fx, W("show the ring around the pointer", "circle", "highlight")),
            Setting("ring.size", "Cursor ring size", "circle.dashed", effects, Fx, W("diameter", "bigger", "smaller", "ring", "presets", "tiny", "small", "regular", "medium", "large", "extra large")),
            Setting("ring.thickness", "Cursor ring border weight", "circle.dashed", effects, Fx, W("line", "thickness", "width", "ring", "presets", "thin", "bold", "heavy")),
            Setting("ring.glow", "Cursor ring glow", "circle.dashed", effects, Fx, W("shine", "halo", "ring", "presets", "none", "decent", "shiny", "cyberpunk")),
            Setting("ring.colour", "Cursor ring colour", "paintpalette", effects, Fx, W("color", "accent", "ring")),
            Setting("ring.clicks", "Cursor ring clicks", "circle.dashed", effects, Fx, W("shrink", "grow", "ripple", "tilt", "press", "ring")),
            Setting("ring.hide", "Hide the cursor ring when idle", "circle.dashed", effects, Fx, W("rests", "attention", "pulse", "ring")),
            Setting("ring.magnifier", "Cursor ring magnifier", "plus.magnifyingglass", effects, Fx, W("hold a key to magnify", "lens", "zoom", "zoom presets")),
            Setting("ring.lens-size", "Cursor ring magnifier lens size", "plus.magnifyingglass", effects, new[] { Presenting, "Effects", "Cursor ring", "Magnifier" }, W("lens size", "diameter", "bigger lens", "smaller lens", "presets", "small", "medium", "large"), "ring.magnifier"),
            Setting("effects.spotlight", "Spotlight effect", "flashlight.on.fill", effects, fxPage, W("dim around the pointer", "vignette", "button effect")),
            Setting("effects.magnifier", "Magnifier effect", "plus.magnifyingglass", effects, fxPage, W("lens", "zoom", "magnify", "button effect")),
            Setting("magnifier.magnification", "Magnifier zoom level", "plus.magnifyingglass", effects, new[] { Presenting, "Effects", "Magnifier" }, W("magnification", "2x", "zoom", "lens")),
            Setting("magnifier.size", "Magnifier lens size", "plus.magnifyingglass", effects, new[] { Presenting, "Effects", "Magnifier" }, W("lens size", "diameter", "bigger lens", "smaller lens", "share of the screen height")),
            Setting("magnifier.live", "Magnifier live view", "plus.magnifyingglass", effects, new[] { Presenting, "Effects", "Magnifier" }, W("update as the screen changes", "frame rate", "fps", "frozen snapshot", "lens")),
            Setting("magnifier.cursor", "Show the pointer inside the lens", "plus.magnifyingglass", effects, new[] { Presenting, "Effects", "Magnifier" }, W("cursor in the magnifier", "pointer in the lens", "magnified pointer", "lens"), "magnifier.live"),
            // Keep Awake
            Setting("awake.toggle", "Keep the PC awake", "cup.and.saucer", keepAwake, awake, W("sleep", "caffeinate", "on or off")),
            Setting("awake.schedules", "Keep Awake schedules", "calendar", keepAwake, awake, W("weekdays", "working hours", "timetable")),
            Setting("awake.duration", "Keep Awake default time", "timer", keepAwake, awake, W("for how long", "until turned off")),
            Setting("awake.screensaver", "Allow the screen saver during Keep Awake", "cup.and.saucer", keepAwake, awake, W("display sleep", "screen saver")),
            Setting("awake.battery", "Turn Keep Awake off on low battery", "battery.25", keepAwake, awake, W("low power")),
            // Keyboard
            Setting("hyper.enabled", "Use a Hyper key", "keyboard.badge.ellipsis", SearchDestination.Page("keyboard"), new[] { Input, "Keyboard" }, W("hyper", "caps lock", "caps lock as hyper", "ctrl alt win shift", "remap caps lock", "modifier")),
            Setting("hyper.key", "Which key is the Hyper key", "keyboard.badge.ellipsis", SearchDestination.Page("keyboard"), new[] { Input, "Keyboard" }, W("caps lock", "right command", "right option", "right control", "right shift", "right win", "right alt", "another key", "hyper")),
            Setting("hyper.tap", "Hyper key tapped on its own", "keyboard.badge.ellipsis", SearchDestination.Page("keyboard"), new[] { Input, "Keyboard" }, W("escape", "tap", "caps lock escape", "hyper")),
            // Hide Desktop and Focus Dim
            Setting("desktop.hide", "Hide the desktop icons", "rectangle.dashed", desktop, dim, W("clean desktop", "wallpaper")),
            Setting("desktop.restore", "Turn Hide Desktop and Focus Dim back on at start", "rectangle.dashed", desktop, dim, W("remember", "restart", "restore")),
            Setting("dim.toggle", "Focus Dim", "moon", desktop, dim, W("dim everything but the active window", "spotlight a window")),
            Setting("dim.strength", "Focus Dim: how dark", "moon", desktop, dim, W("strength", "dimming", "darkness")),
            Setting("dim.mode", "Focus Dim: what stays bright", "moon", desktop, dim, W("active window", "all windows")),
            Setting("dim.style", "Focus Dim: what it does to the rest", "moon", desktop, dim, W("dim", "blur", "dim and blur", "frosted", "soften", "blurry", "style")),
            Setting("dim.blur", "Focus Dim: blur amount", "moon", desktop, dim, W("blur", "blur radius", "soft shapes", "frosted", "how blurry"), "dim.style"),
            // Workspaces: what an app's More menu holds
            Setting("workspace.window-title", "Workspace app: only a window with a title", "rectangle.3.group", workspaces, new[] { Desktop, "Workspaces", "An app's More menu" }, W("any window of the app", "window title", "title contains", "match a window", "which window"), "workspace.window-title"),
            Setting("workspace.minimise", "Workspace app: minimise it after placing", "rectangle.3.group", workspaces, new[] { Desktop, "Workspaces", "An app's More menu" }, W("minimize", "hide after placing", "tuck away", "taskbar"), "workspace.window-title"),
            // Mirror
            Setting("mirror.toggle", "Show the Mirror", "person.crop.circle", mirror, mir, W("camera", "webcam", "selfie")),
            Setting("mirror.camera", "Mirror camera", "camera", mirror, mir, W("webcam", "which camera")),
            Setting("mirror.flip", "Flip the Mirror like a mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right", mirror, mir, W("reverse", "selfie")),
            Setting("mirror.quality", "Mirror picture quality", "video", mirror, mir, W("resolution", "frame rate", "fps", "720p", "1080p")),
            Setting("mirror.shape", "Mirror shape and size", "square.on.circle", mirror, mir, W("circle", "squircle", "diamond", "border", "proportions")),
            Setting("mirror.position", "Mirror position", "rectangle.inset.bottomtrailing.filled", mirror, mir, W("corner", "where", "screen")),
            // Audio
            Setting("audio.enabled", "Show Output and Input in the tray panel", "speaker.wave.2", SearchDestination.Page("audio"), new[] { Media, "Audio" }, W("audio switcher", "sound menu", "speakers", "microphone", "on or off", "audio.enabled")),
            Setting("audio.keepMuted", "Keep muted devices muted", "speaker.slash", SearchDestination.Page("audio"), new[] { Media, "Audio" }, W("mute", "persistent mute", "stay muted", "unmute", "re-mute", "headphones unplugged", "audio.keepMuted")),
            Setting("audio.micPill", "Push-to-talk and the mic pill", "mic", SearchDestination.Page("audio"), new[] { Media, "Audio" }, W("push to talk", "push to mute", "mute", "cough")),
            Setting("audio.show", "Show a device in the menu", "list.bullet", SearchDestination.Page("audio"), new[] { Media, "Audio" }, W("show in menu", "hide a device", "hide zoom", "virtual device", "output list", "input list", "audio.hiddenDevices")),
            // Teleprompter
            Setting("teleprompter.mode", "Teleprompter mode", "text.alignleft", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter" }, W("manual", "pace", "voice", "scroll", "follow my voice")),
            Setting("teleprompter.pace", "Teleprompter pace", "text.alignleft", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter" }, W("words a minute", "wpm", "speed", "scroll speed", "finish in")),
            Setting("teleprompter.clicker", "Teleprompter clicker step", "text.alignleft", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter" }, W("presenter remote", "a sentence", "a paragraph", "next line")),
            Setting("teleprompter.look", "Teleprompter text size and colours", "textformat.size", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter", "Appearance" }, W("font size", "opacity", "line spacing", "margins", "mirror", "colour")),
            Setting("teleprompter.capture", "Hide the teleprompter from screen sharing", "eye.slash", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter", "Privacy" }, W("zoom share", "recording", "exclude from capture", "screen share")),
            Setting("teleprompter.voice", "Teleprompter Voice mode", "mic", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter", "Voice mode" }, W("speech model", "microphone", "whisper", "follow my voice")),
            Setting("teleprompter.shortcuts", "Teleprompter shortcuts", "keyboard", SearchDestination.Page("teleprompter"), new[] { Presenting, "Teleprompter", "Keyboard shortcuts" }, W("hotkey", "keys", "play pause")),
            // Talk Timer
            Setting("talk-timer.duration", "Talk Timer duration", "stopwatch", SearchDestination.Page("talkTimer"), new[] { Presenting, "Talk Timer" }, W("minutes", "preset", "length", "countdown", "default time")),
            Setting("talk-timer.haptics", "Talk Timer haptic pacing cues", "hand.tap", SearchDestination.Page("talkTimer"), new[] { Presenting, "Talk Timer" }, W("vibration", "halfway", "warning", "overtime", "waveform", "spotlight 2", "mx master 4")),
            Setting("talk-timer.capture", "Hide the talk timer pill from screen sharing", "eye.slash", SearchDestination.Page("talkTimer"), new[] { Presenting, "Talk Timer" }, W("pill", "exclude from capture", "zoom share", "recording", "position", "opacity")),
            Setting("talk-timer.teleprompter", "Sync Talk Timer with Teleprompter", "text.alignleft", SearchDestination.Page("talkTimer"), new[] { Presenting, "Talk Timer" }, W("teleprompter", "autocue", "play pause", "linked")),
            // Desk KVM
            Setting("desk-kvm.monitors", "Desk KVM monitors", "display", SearchDestination.Page("deskKvm"), new[] { Media, "Desk KVM" }, W("brightness", "contrast", "ddc", "external display", "refresh", "monitor")),
            Setting("desk-kvm.input", "Desk KVM monitor input source", "display.2", SearchDestination.Page("deskKvm"), new[] { Media, "Desk KVM" }, W("hdmi", "displayport", "usb-c", "input", "switch input", "ddc", "vcp")),
            Setting("desk-kvm.host-switch", "Desk KVM Easy-Switch host switching", "rectangle.connected.to.line.below", SearchDestination.Page("deskKvm"), new[] { Media, "Desk KVM" }, W("easy-switch", "channel", "logitech", "mx master", "opt in", "switch computer")),
            Setting("desk-kvm.presets", "Desk KVM presets", "display.2", SearchDestination.Page("deskKvm"), new[] { Media, "Desk KVM" }, W("switch to mac", "switch to pc", "desk preset", "one click", "bright day", "evening")),
            // Pointer tools
            Setting("wrap.toggle", "Cursor Wrap", "arrow.left.arrow.right", tools, pt, W("wrap the pointer around the edges", "edge of the screen")),
            Setting("autohide.toggle", "Auto Hide Cursor", "eye.slash", tools, pt, W("hide the pointer when it is not moving", "idle", "typing")),
            Setting("autohide.delay", "Auto Hide delay", "timer", tools, pt, W("hide after", "seconds"), "autohide.toggle"),
            Setting("find.toggle", "Find my pointer", "flashlight.on.fill", tools, pt, W("spotlight", "double tap", "shine on the pointer", "locate the cursor", "lost the pointer")),
            Setting("find.size", "Find my pointer circle size", "flashlight.on.fill", tools, new[] { Input, "Pointer tools", "Find my pointer" }, W("spotlight radius", "bigger circle"), "find.toggle"),
            Setting("find.dark", "Find my pointer: how dark", "flashlight.on.fill", tools, new[] { Input, "Pointer tools", "Find my pointer" }, W("spotlight dim", "darkness"), "find.toggle"),
            Setting("jump.toggle", "Mouse Jump", "rectangle.on.rectangle", tools, pt, W("jump the pointer between displays", "map of displays", "multiple monitors")),
            // Always On Top
            Setting("pin.shortcut", "Always On Top shortcut", "pin", pin, pinCrumb, W("hotkey", "pin the front window")),
            Setting("pin.opacity", "Always On Top opacity", "pin", pin, pinCrumb, W("transparency", "see through")),
            // Zoom and Draw
            Setting("zoom.shortcuts", "Zoom, Draw and break timer shortcuts", "plus.magnifyingglass", zoom, zd, W("hotkey", "keys")),
            Setting("zoom.start", "Zoom start level", "plus.magnifyingglass", zoom, new[] { Presenting, "Zoom and Draw", "Zoom" }, W("magnification", "start at")),
            Setting("cover.boxes", "Cover boxes and privacy curtain", "eye.slash", zoom, new[] { Presenting, "Zoom and Draw", "Screen share covers" }, W("redact", "hide", "blur", "privacy", "curtain", "screen share")),
            Setting("draw.live", "Live draw and laser ink", "pencil.tip", zoom, new[] { Presenting, "Zoom and Draw", "Live draw" }, W("annotate", "laser", "step stamps", "click through")),
            Setting("draw.colour", "Pen colour", "pencil.tip", zoom, new[] { Presenting, "Zoom and Draw", "Draw" }, W("color", "ink")),
            Setting("draw.width", "Pen width", "pencil.tip", zoom, new[] { Presenting, "Zoom and Draw", "Draw" }, W("thickness", "ink", "stroke")),
            Setting("break.length", "Break timer length", "timer", zoom, new[] { Presenting, "Zoom and Draw", "Break timer" }, W("minutes", "countdown", "pomodoro")),
            // Keystrokes
            Setting("keys.enabled", "Keystrokes on or off", "keyboard", keys, ks, W("key caps", "sounds")),
            Setting("keys.show", "Show the keys on screen", "keyboard", keys, kc, W("key caps", "display keys")),
            Setting("keys.style", "Key cap style", "keyboard", keys, kc, W("glass", "flat", "retro", "look"), "keys.show"),
            Setting("keys.size", "Key cap size", "keyboard", keys, kc, W("bigger", "smaller", "text size"), "keys.show"),
            Setting("keys.position", "Key cap position", "keyboard", keys, kc, W("corner", "where"), "keys.show"),
            Setting("keys.sound", "Play keyboard sounds", "speaker.wave.2", keys, kb, W("click", "clacky", "typewriter", "audio")),
            Setting("keys.volume", "Keyboard sound volume", "speaker.wave.2", keys, kb, W("loudness", "quieter"), "keys.sound"),
            Setting("keys.bell", "Typewriter bell on Return", "bell", keys, kb, W("ding", "return key"), "keys.sound"),
            // The other groups
            Setting("pointer.slow", "Slow pointer speed", "cursorarrow.motionlines", pointer, sharedPointer, W("dpi", "cpi", "sensitivity", "sniper", "precision", "pointer speed")),
            Setting("wheel.direction", "Wheel direction", "arrow.up.and.down.circle", wheel, sharedWheel, W("natural", "reverse", "invert", "scroll direction", "traditional")),
            Setting("wheel.smooth", "Smooth scrolling", "arrow.up.and.down.circle", wheel, sharedWheel, W("glide", "inertia", "acceleration")),
            Setting("wheel.ball", "Ball scroll speed", "arrow.up.and.down.circle", wheel, new[] { Input, "Wheel & Scrolling", "Scroll mode" }, W("trackball scroll", "scroll mode", "speed")),
            Setting("wheel.invert", "Invert the ball's scroll direction", "arrow.up.and.down.circle", wheel, new[] { Input, "Wheel & Scrolling", "Scroll mode" }, W("reverse", "vertical", "natural")),
            Setting("momentum.scroll", "Inertia scrolling", "arrow.up.and.down.circle", wheel, new[] { Input, "Wheel & Scrolling", "Inertia scrolling" }, W("momentum", "inertia", "coast", "flywheel", "glide", "keep scrolling", "trackball", "free spin", "flick", "trackpad")),
            Setting("momentum.cursor", "Cursor coast", "hand.tap", SearchDestination.Device("trackpad", "trackpad.gestures"), new[] { Devices, "Trackpad", "Coast" }, W("momentum", "inertia", "coast", "flywheel", "glide", "trackball", "pointer keeps moving", "flick")),
            Setting("automation.allow", "Allow automation", "bolt.horizontal", automation, new[] { Perch, "Automation" }, W("control server", "stream deck", "shortcuts", "perch tool")),
            Setting("automation.links", "Allow perch:// links", "link", automation, new[] { Perch, "Automation" }, W("url scheme", "links"), "automation.allow"),
            Setting("automation.links-any", "Let links run any command", "link", automation, new[] { Perch, "Automation", "Switches" }, W("button actions", "macros", "guarded commands", "perch links", "safe commands")),
            Setting("automation.tool", "Add perch to my PATH", "bolt.horizontal", automation, new[] { Perch, "Automation", "The perch tool" }, W("terminal", "command line", "cli", "path", "powershell", "cmd", "install the perch tool", "environment variable")),
            Setting("automation.shortcuts", "Power Automate for desktop", "bolt.horizontal", automation, new[] { Perch, "Automation", "Power Automate" }, W("power automate", "run application", "run powershell script", "flow", "automate", "workflow")),
            Setting("automation.token", "Make a new automation token", "key", automation, new[] { Perch, "Automation", "Connection" }, W("token", "copy token", "secret", "new token", "port", "stream deck")),
            Setting("backup.auto", "Back up automatically", "externaldrive", backup, sharedBackup, W("daily", "keep backups", "copy")),
            Setting("backup.macros", "Include keyboard macros in Perch backups", "externaldrive", backup, sharedBackup, W("keyboard macros", "passphrase", "sealed", "encrypted", "password", "macros in a backup")),
            Setting("sync.toggle", "Sync this PC", "arrow.triangle.2.circlepath", backup, sharedBackup, W("webdav", "other pcs", "keep in step")),
            // Perch Settings (the Windows General page)
            Setting("settings.appearance", "Appearance: light or dark", "circle.lefthalf.filled", general, sharedPerch, W("dark mode", "light mode", "theme", "system")),
            Setting("settings.colour", "Colour theme", "paintpalette", general, sharedPerch, W("accent", "accent colour", "seed colour", "colour scheme", "perch green", "system accent", "violet", "ocean", "amber", "rose", "material")),
            Setting("settings.palette", "Palette style: vivid or soft", "circle.lefthalf.striped.horizontal", general, sharedPerch, W("vivid", "soft", "muted", "calm", "bold", "colourful", "tonal spot", "palette", "less colour", "material")),
            Setting("settings.font", "Interface font", "textformat", general, sharedPerch, W("typeface", "text", "san francisco", "roboto", "material")),
            Setting("settings.login", "Open Perch at login", "power", general, sharedPerch, W("startup", "launch at login", "start with windows", "sign in")),
            Setting("settings.menubar", "Tray icon picture", "menubar.rectangle", general, sharedPerch, W("menu bar icon", "status item", "bird", "mouse", "trackball", "keyboard", "keep awake mark", "notification area", "near the clock")),
            Setting("settings.config", "Configuration file", "doc.text", general, sharedPerch, W("json", "open in editor", "open folder", "settings file")),
            Setting("settings.reset", "Reset everything to defaults", "arrow.counterclockwise", general, sharedPerch, W("reset everything", "factory reset", "start again", "clear all settings", "default settings", "wipe", "undo")),
            Setting("settings.updates", "Check for Updates", "arrow.triangle.2.circlepath", general, sharedPerch, W("update", "upgrade", "new version", "latest")),
            Setting("settings.welcome", "Show the welcome window", "house", general, sharedPerch, W("welcome", "first run", "greeting", "where perch lives", "tray", "getting started", "intro")),
            // Typing Test
            Setting("typing.keyboard", "Typing Test: show the on-screen keyboard", "keyboard", typing, new[] { Input, "Typing Test" }, W("show keyboard", "next key lit", "missed keys", "touch typing", "key guide")),
            // A device's own settings
            Setting("device.dpi", "Pointer resolution (DPI or CPI)", "computermouse", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Settings page" }, W("dpi", "cpi", "sensitivity", "pointer speed", "resolution", "stages")),
            Setting("device.scroll-force", "Scroll force (ratchet strength)", "computermouse", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Settings page" }, W("torque", "ratchet strength", "wheel resistance", "how hard the wheel clicks", "mx master 4", "device.scrollForce")),
            Setting("device.haptic-power-save", "Haptics battery saving", "battery.25percent", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Settings page" }, W("battery saver", "turn haptics off", "low battery", "power saving", "haptic feedback", "device.hapticPowerSave")),
            Setting("device.panel-press", "Haptic panel press force", "hand.tap", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Settings page" }, W("force", "click pressure", "how hard to press", "light", "medium", "hard", "firm", "sense panel", "device.panelPress")),
            Setting("device.easy-switch", "Easy-Switch channels", "rectangle.connected.to.line.below", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Settings page" }, W("channel", "host", "paired computers", "bolt", "bluetooth", "switch computer")),
            Setting("device.actions-ring", "Actions Ring", "circle.circle", SearchDestination.Hub("devices"), new[] { Devices, "a mouse's Buttons page" }, W("ring", "radial", "marking menu", "actions ring", "wheel menu", "hold", "radial menu", "pie menu", "slots")),
            Setting("device.app-profiles", "Per-app buttons (app profiles)", "app.dashed", devices, new[] { Devices, "a mouse's Buttons page" }, W("per app", "profile", "different buttons in one app", "add app", "remove profile", "in app", "any app", "use the app in front")),
            Setting("device.firmware", "Keyboard firmware", "cpu", devices, new[] { Devices, "a keyboard's Firmware page" }, W("firmware version", "update", "flash", "bootloader", "dfu", "keychron", "qmk", "vial")),
            Setting("device.heatmap", "Key use heat map", "waveform.path.ecg", devices, new[] { Devices, "a keyboard's Health page" }, W("busiest keys", "most pressed", "key counts", "orange", "typing statistics", "heatmap")),
            Setting("device.never-pressed", "Keys never pressed", "waveform.path.ecg", devices, new[] { Devices, "a keyboard's Health page" }, W("unused keys", "never used", "not pressed", "dead keys", "health")),
            Setting("device.card-picture", "Keyboard card picture", "photo", devices, new[] { Devices, "a keyboard's Keys page" }, W("photo of the keyboard", "home card", "choose photo", "use the drawing", "picture")),
            Setting("device.native-bytes", "Native key action: bytes in hex", "keyboard", devices, new[] { Devices, "a keyboard's Keys page", "Native actions" }, W("raw bytes", "hex", "firmware bytes", "rmk", "ergohaven", "velvet", "custom action", "postcard")),
        };
    }

    /// <summary>The Mac settings entries Windows leaves out, with why (a test holds this list to the Mac's ids).</summary>
    public static readonly IReadOnlyDictionary<string, string> MacOnlySettings = new Dictionary<string, string>
    {
        ["settings.permissions"] = "Windows has no Accessibility, Input Monitoring or Screen Recording permissions to grant",
        ["settings.dock"] = "The Mac's Dock icon",
        ["settings.haptic"] = "Windows has no Force Touch trackpad to tap (the rules are kept in Perch.Core.Design.HapticRules)",
    };

    /// <summary>The Mac pages Windows does not have, with why (a test holds this list to the Mac's page ids).</summary>
    public static readonly IReadOnlyDictionary<string, string> MacOnlyPages = new Dictionary<string, string>();

    /// <summary>The settings entries only Windows has (the Mac has no row for them), with why. A test holds this list to the Mac's ids the other way round.</summary>
    public static readonly IReadOnlyDictionary<string, string> WindowsOnlySettings = new Dictionary<string, string>
    {
        ["settings.welcome"] = "The Mac opens its welcome window from the menu bar's Permissions item and has no row for it in Perch Settings; Windows has a button to show it again",
    };

    /// <summary>The one place a device's own page can be reached from a name: the device page names, for the entries the app builds per device.</summary>
    public static readonly IReadOnlyDictionary<string, string> DevicePageSymbols = new Dictionary<string, string>
    {
        ["settings"] = "slider.horizontal.3", ["buttons"] = "computermouse", ["effects"] = "sparkles", ["keys"] = "keyboard", ["macros"] = "record.circle",
        ["menus"] = "lightbulb", ["vialSettings"] = "gearshape.2", ["dynamicEntries"] = "square.stack.3d.up", ["vialAdvanced"] = "slider.horizontal.below.rectangle",
        ["keyTester"] = "keyboard.badge.eye", ["history"] = "clock.arrow.circlepath", ["trackpad"] = "hand.tap", ["health"] = "waveform.path.ecg", ["firmware"] = "cpu",
    };

    /// <summary>Every fixed entry: pages, then settings.</summary>
    public static IReadOnlyList<SearchEntry> All => Pages.Concat(EnrichedSettings).ToList();

    /// <summary>The anchors the pages must carry: the id of the row each setting entry scrolls to.</summary>
    public static IReadOnlyCollection<string> Anchors => Settings.Select(s => s.Anchor!).Distinct().OrderBy(a => a, StringComparer.Ordinal).ToList();

    // ---- Automation settings

    /// <summary>Where each setting automation can read and change lives, so the generated entries open the right page. A setting not listed here is skipped.</summary>
    public static readonly IReadOnlyDictionary<string, (string Title, SearchDestination Destination, string[] Crumb, string? Anchor)> AutomationSettingPlaces =
        new Dictionary<string, (string, SearchDestination, string[], string?)>
        {
            ["scroll.direction"] = ("Wheel direction", SearchDestination.Page("wheel"), new[] { Input, "Wheel & Scrolling" }, "wheel.direction"),
            ["scroll.smooth"] = ("Smooth scrolling", SearchDestination.Page("wheel"), new[] { Input, "Wheel & Scrolling" }, "wheel.smooth"),
            ["pointer.slowFactor"] = ("Slow pointer speed", SearchDestination.Page("pointer"), new[] { Input, "Pointer Speed" }, "pointer.slow"),
            ["keep-awake.allowScreenSaver"] = ("Allow the screen saver during Keep Awake", SearchDestination.Page("keepAwake"), new[] { Desktop, "Keep Awake" }, "awake.screensaver"),
            ["focus-dim.mode"] = ("Focus Dim: what stays bright", SearchDestination.Page("desktop"), new[] { Desktop, "Hide Desktop and Focus Dim" }, "dim.mode"),
            ["focus-dim.strength"] = ("Focus Dim: how dark", SearchDestination.Page("desktop"), new[] { Desktop, "Hide Desktop and Focus Dim" }, "dim.strength"),
            ["keystrokes.showKeys"] = ("Show the keys on screen", SearchDestination.Page("keystrokes"), new[] { Presenting, "Keystrokes" }, "keys.show"),
            ["keystrokes.sound"] = ("Play keyboard sounds", SearchDestination.Page("keystrokes"), new[] { Presenting, "Keystrokes" }, "keys.sound"),
            ["keystrokes.volume"] = ("Keyboard sound volume", SearchDestination.Page("keystrokes"), new[] { Presenting, "Keystrokes" }, "keys.volume"),
            ["keystrokes.returnBell"] = ("Typewriter bell on Return", SearchDestination.Page("keystrokes"), new[] { Presenting, "Keystrokes" }, "keys.bell"),
        };

    /// <summary>
    /// Commands that are safe to run straight from the palette: harmless ones, so choosing one just does it. Reading and changing a setting by key is
    /// for scripts, so those two are left out (the settings themselves are found as settings).
    /// </summary>
    public static IReadOnlyList<AutomationCommandInfo> RunnableCommands() =>
        Automation.Commands.Where(c => c.Safety == AutomationSafety.Safe && c.Id is not ("setting.get" or "setting.set" or "teleprompter.speed" or "teleprompter.jump" or "teleprompter.open" or "talk-timer.adjust" or "desk-kvm.brightness" or "desk-kvm.contrast" or "audio.list")).ToList();

    /// <summary>The command entries: what the automation commands are called on the Automation page, found by what they do.</summary>
    public static List<SearchEntry> CommandEntries() =>
        RunnableCommands().Select(c => new SearchEntry($"command:{c.Id}", c.Title, new[] { c.Summary, c.Id.Replace('.', ' ') }, Array.Empty<string>(),
                                                     SearchDestination.Command(c.Id), null, SearchEntryKind.Command, SymbolForCommand(c.Id), c.Summary)).ToList();

    internal static string SymbolForCommand(string id)
    {
        var feature = id.Split('.')[0];
        return feature switch
        {
            "keep-awake" => "cup.and.saucer",
            "focus-dim" => "moon",
            "hide-desktop" => "rectangle.dashed",
            "mirror" => "person.crop.circle",
            "keystrokes" or "key-caps" => "keyboard",
            "key-sound" => "speaker.wave.2",
            "cursor-ring" => "circle.dashed",
            "cursor-wrap" => "arrow.left.arrow.right",
            "auto-hide-cursor" => "eye.slash",
            "spotlight" => "flashlight.on.fill",
            "always-on-top" => "pin",
            "mouse-jump" => "rectangle.on.rectangle",
            "zoom" => "plus.magnifyingglass",
            "draw" => "pencil.tip",
            "break" => "timer",
            "teleprompter" => "text.alignleft",
            "talk-timer" => "stopwatch",
            "desk-kvm" => "display.2",
            "scene" => "sparkles",
            "perch" => "pause.circle",
            _ => "bolt",
        };
    }

    /// <summary>An entry for each saved scene: one to toggle it, one to open it on the Scenes page.</summary>
    public static List<SearchEntry> SceneEntries(IEnumerable<PerchScene> scenes) =>
        scenes.SelectMany(s => new[]
        {
            new SearchEntry($"scene.toggle:{s.Id}", $"Toggle {s.Name}", new[] { "scene", "switch", "preset", s.Name }, new[] { Presenting, "Scenes" },
                            SearchDestination.Command("scene.toggle", new Dictionary<string, string> { ["id"] = s.Id }), null, SearchEntryKind.Command, s.SafeIcon),
            new SearchEntry($"scene:{s.Id}", s.Name, new[] { "scene", "edit", "preset" }, new[] { Presenting, "Scenes" },
                            SearchDestination.Page("scenes"), $"scene:{s.Id}", SearchEntryKind.Workspace, s.SafeIcon),
        }).ToList();

    /// <summary>An entry for each saved Desk KVM preset: one to run it, one to open it on the Desk KVM page.</summary>
    public static List<SearchEntry> DeskKvmEntries(IEnumerable<DeskKvmPreset> presets) =>
        presets.SelectMany(p => new[]
        {
            new SearchEntry($"desk-kvm.preset:{p.Id}", $"Run {p.Name}", new[] { "desk kvm", "kvm", "monitor", "preset", p.Name }, new[] { Media, "Desk KVM" },
                            SearchDestination.Command("desk-kvm.preset", new Dictionary<string, string> { ["id"] = p.Id }), null, SearchEntryKind.Command, p.SafeIcon),
            new SearchEntry($"desk-kvm:{p.Id}", p.Name, new[] { "desk kvm", "kvm", "edit", "preset" }, new[] { Media, "Desk KVM" },
                            SearchDestination.Page("deskKvm"), $"desk-kvm:{p.Id}", SearchEntryKind.Workspace, p.SafeIcon),
        }).ToList();

    /// <summary>An entry for each saved workspace: one to run it, one to open it on the Workspaces page.</summary>
    public static List<SearchEntry> WorkspaceEntries(IEnumerable<Workspace> workspaces) =>
        workspaces.SelectMany(w => new[]
        {
            new SearchEntry($"workspace.run:{w.Id}", $"Run {w.Name}", new[] { "workspace", "open apps", "arrange windows", w.Name }, new[] { Desktop, "Workspaces" },
                            SearchDestination.Command("workspace.run", new Dictionary<string, string> { ["id"] = w.Id }), null, SearchEntryKind.Workspace, "play.rectangle"),
            new SearchEntry($"workspace:{w.Id}", w.Name, new[] { "workspace", "edit", "apps" }, new[] { Desktop, "Workspaces" },
                            SearchDestination.Page("workspaces"), $"workspace:{w.Id}", SearchEntryKind.Workspace, "rectangle.3.group"),
        }).ToList();

    /// <summary>The settings, each also found by the key automation knows it by (<c>focus-dim.strength</c>) and by what the settings table says it does.</summary>
    public static IReadOnlyList<SearchEntry> EnrichedSettings { get; } = Enrich();

    private static IReadOnlyList<SearchEntry> Enrich()
    {
        var bySetting = new Dictionary<string, List<string>>();
        foreach (var s in Automation.Settings)
        {
            if (!AutomationSettingPlaces.TryGetValue(s.Key, out var place) || place.Anchor is not { } id) continue;
            var key = "setting:" + id;
            if (!bySetting.TryGetValue(key, out var list)) bySetting[key] = list = new List<string>();
            list.Add(s.Key); list.Add(s.Summary);
        }
        return Settings.Select(e => bySetting.TryGetValue(e.Id, out var extra) ? e with { Keywords = e.Keywords.Concat(extra).ToList() } : e).ToList();
    }
}
