namespace Perch.Core.Actions;

/// <summary>How one catalogue id (or Mac system action name) is done on Windows.</summary>
public abstract record WinAction
{
    public sealed record Keys(string Chord) : WinAction;
    public sealed record Sequence(string Chords) : WinAction;     // "shift+home,delete"
    public sealed record Helper(string Name) : WinAction;
    public sealed record Unavailable(string Reason) : WinAction;
}

/// <summary>
/// The Windows equivalent of every catalogue id that is a keystroke or a named system action on the Mac.
/// Mac "command" shortcuts become Ctrl; Mission Control becomes Task View; and so on. Ids with no honest
/// Windows equivalent are marked unavailable with the reason, rather than guessed.
/// </summary>
public static class WindowsTable
{
    private static WinAction K(string chord) => new WinAction.Keys(chord);
    private static WinAction No(string why) => new WinAction.Unavailable(why);
    private static WinAction H(string name) => new WinAction.Helper(name);

    public static readonly IReadOnlyDictionary<string, WinAction> Map = new Dictionary<string, WinAction>
    {
        // Scrolling
        ["pageUp"] = K("pageup"), ["pageDown"] = K("pagedown"), ["home"] = K("home"), ["end"] = K("end"),

        // Windows and desktops
        ["missionControl"] = K("win+tab"),
        ["appExpose"] = No("Windows has no App Exposé equivalent"),
        ["showDesktop"] = K("win+d"),
        ["spaceLeft"] = K("ctrl+win+left"),
        ["spaceRight"] = K("ctrl+win+right"),
        ["switchApp"] = K("alt+tab"),
        ["closeWindow"] = K("alt+f4"),
        ["minimise"] = K("win+down"),
        ["fullScreen"] = K("f11"),
        ["snapLeft"] = K("win+left"), ["snapRight"] = K("win+right"), ["snapTop"] = K("win+up"), ["snapBottom"] = K("win+down"),
        ["maximise"] = K("win+up"),
        ["centreWindow"] = H("centreWindow"),
        ["nextDisplay"] = K("win+shift+right"),
        // Layouts Windows has no key for: done by Perch itself (WindowLayoutRunner), the same places the Mac's window actions use.
        ["firstTwoThirds"] = H("firstTwoThirds"), ["lastThird"] = H("lastThird"), ["centreHalf"] = H("centreHalf"),
        ["topLeft"] = H("topLeft"), ["topRight"] = H("topRight"), ["bottomLeft"] = H("bottomLeft"), ["bottomRight"] = H("bottomRight"),
        ["firstThird"] = H("firstThird"), ["centreThird"] = H("centreThird"), ["centreTwoThirds"] = H("centreTwoThirds"), ["lastTwoThirds"] = H("lastTwoThirds"),
        ["almostMaximise"] = H("almostMaximise"), ["maximiseHeight"] = H("maximiseHeight"), ["restoreWindow"] = H("restoreWindow"),
        ["makeSmaller"] = H("makeSmaller"), ["makeLarger"] = H("makeLarger"),
        ["moveLeft"] = H("moveLeft"), ["moveRight"] = H("moveRight"), ["moveUp"] = H("moveUp"), ["moveDown"] = H("moveDown"),
        ["previousDisplay"] = H("previousDisplay"),
        ["nextWindow"] = No("Windows has no next-window-of-this-app key"),
        ["previousWindow"] = No("Windows has no previous-window-of-this-app key"),
        ["hideApp"] = No("Windows cannot hide an app"),
        ["hideOthers"] = No("Windows cannot hide other apps"),
        ["newWindow"] = K("ctrl+n"),
        ["quitApp"] = K("alt+f4"),

        // Editing
        ["copy"] = K("ctrl+c"), ["paste"] = K("ctrl+v"), ["cut"] = K("ctrl+x"), ["undo"] = K("ctrl+z"), ["redo"] = K("ctrl+y"),
        ["selectAll"] = K("ctrl+a"), ["save"] = K("ctrl+s"), ["find"] = K("ctrl+f"), ["print"] = K("ctrl+p"),
        ["pastePlain"] = K("ctrl+shift+v"),
        ["deleteWord"] = K("ctrl+backspace"),
        ["deleteLine"] = new WinAction.Sequence("shift+home,delete"),
        ["deleteKey"] = K("backspace"), ["escape"] = K("esc"), ["returnKey"] = K("enter"),

        // Browser and tabs
        ["newTab"] = K("ctrl+t"), ["closeTab"] = K("ctrl+w"), ["reopenTab"] = K("ctrl+shift+t"),
        ["nextTab"] = K("ctrl+tab"), ["previousTab"] = K("ctrl+shift+tab"),
        ["reload"] = K("f5"), ["navBack"] = K("alt+left"), ["navForward"] = K("alt+right"),
        ["zoomIn"] = K("ctrl+plus"), ["zoomOut"] = K("ctrl+minus"), ["zoomReset"] = K("ctrl+0"),
        ["addressBar"] = K("ctrl+l"),

        // Screenshots (Windows: Snipping Tool and the Print Screen key)
        ["screenshotArea"] = K("win+shift+s"),
        ["screenshotScreen"] = K("win+printscreen"),
        ["screenshotTools"] = K("win+shift+s"),
        ["screenshotWindow"] = K("win+shift+s"),                 // opens the snip bar: choose Window mode
        ["screenshotFrontWindow"] = K("alt+printscreen"),        // to the clipboard
        ["screenshotPointerScreen"] = K("win+printscreen"),
        ["screenshotTimer"] = No("The Snipping Tool delay needs its own window"),
        ["screenshotAreaClipboard"] = K("win+shift+s"),
        ["screenshotWindowClipboard"] = K("win+shift+s"),
        ["screenshotFrontWindowClipboard"] = K("alt+printscreen"),
        ["screenshotScreenClipboard"] = K("printscreen"),

        // Screen tools and typing
        ["copyTextFromScreen"] = K("win+shift+t"),               // PowerToys Text Extractor
        ["pickColour"] = K("win+shift+c"),                       // PowerToys Color Picker
        ["typeDate"] = H("typeDate"), ["typeDateTime"] = H("typeDateTime"), ["typeDateLong"] = H("typeDateLong"),
        ["toggleDarkMode"] = H("toggleDarkMode"),

        // The cursor ring: the Pointer feature plugs these in at start-up (they need a press and a release), so this answer is only for a build without it
        ["ringLens"] = No("The cursor ring is provided by the Pointer feature"),
        ["ringLensToggle"] = No("The cursor ring is provided by the Pointer feature"),
        ["cheatSheet"] = No("The cheat sheet is provided by the Pointer feature"),
        ["cheatSheetToggle"] = No("The cheat sheet is provided by the Pointer feature"),
        ["toggleCursorRing"] = No("The cursor ring is provided by the Pointer feature"),
        ["toggleKeystrokes"] = No("Keystrokes is provided by the Pointer feature"),
        ["toggleKeepAwake"] = No("Keep Awake is provided by the Pointer feature"),
        ["toggleHideDesktop"] = No("Hide Desktop is provided by the Pointer feature"),
        ["toggleFocusDim"] = No("Focus Dim is provided by the Pointer feature"),
        ["toggleMirror"] = No("Mirror is provided by the Pointer feature"),
        ["toggleAlwaysOnTop"] = No("Always On Top is provided by the Pointer feature"),
        ["zoomStill"] = No("Zoom and Draw is provided by the Pointer feature"),
        ["zoomDraw"] = No("Zoom and Draw is provided by the Pointer feature"),
        ["coverBoxes"] = No("Cover boxes are provided by the Pointer feature"),
        ["coverEdit"] = No("Cover boxes are provided by the Pointer feature"),
        ["privacyCurtain"] = No("Cover boxes are provided by the Pointer feature"),
        ["pushToTalk"] = No("Push-to-talk is provided by the Pointer feature"),
        ["pushToMute"] = No("Push-to-mute is provided by the Pointer feature"),
        ["toggleRatchet"] = No("The ratchet toggle is provided by the Logitech feature"),
        ["liveDraw"] = No("Zoom and Draw is provided by the Pointer feature"),
        ["liveDrawThrough"] = No("Zoom and Draw is provided by the Pointer feature"),
        ["breakTimer"] = No("The break timer is provided by the Pointer feature"),

        // System
        ["spotlight"] = K("win+s"),
        ["emoji"] = K("win+period"),
        ["lockScreen"] = H("lock"),
        ["launchpad"] = K("win"),
        ["forceQuit"] = K("ctrl+shift+esc"),
        ["toggleDock"] = No("No equivalent of hiding the Dock"),
        ["switchInput"] = K("win+space"),
        ["lookUp"] = No("No equivalent of Look Up"),
        ["sleepDisplay"] = H("sleepDisplay"),
        ["screenSaver"] = H("screenSaver"),
        ["openFinder"] = H("openFinder"),
        ["openDownloads"] = H("openDownloads"),
        ["openHome"] = H("openHome"),
        ["teleprompterToggle"] = H("teleprompterToggle"),
        ["teleprompterPlayPause"] = H("teleprompterPlayPause"),
        ["teleprompterFaster"] = H("teleprompterFaster"),
        ["teleprompterSlower"] = H("teleprompterSlower"),
        ["teleprompterBack"] = H("teleprompterBack"),
        ["teleprompterForward"] = H("teleprompterForward"),
        ["teleprompterPrevSection"] = H("teleprompterPrevSection"),
        ["teleprompterNextSection"] = H("teleprompterNextSection"),
    };

    public static readonly IReadOnlyDictionary<string, ushort> MediaKeys = new Dictionary<string, ushort>
    {
        ["playPause"] = VirtualKeys.MediaPlayPause, ["next"] = VirtualKeys.MediaNext, ["previous"] = VirtualKeys.MediaPrev,
        ["volumeUp"] = VirtualKeys.VolumeUp, ["volumeDown"] = VirtualKeys.VolumeDown, ["mute"] = VirtualKeys.VolumeMute,
    };

    /// <summary>The helper names the Windows layer must implement.</summary>
    public static IEnumerable<string> HelperNames =>
        Map.Values.OfType<WinAction.Helper>().Select(h => h.Name).Distinct();
}
