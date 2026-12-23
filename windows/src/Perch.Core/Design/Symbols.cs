namespace Perch.Core.Design;

/// <summary>
/// The icon names the shared catalogues (Home's quick actions, Search) carry are the Mac's (SF Symbols), so a catalogue entry means the same
/// on both. This maps each one to the name of a Fluent System icon as WPF-UI spells it (a member of <c>SymbolRegular</c>, for example
/// <c>DrinkCoffee24</c>). The UI turns the text into the enum with <c>Enum.TryParse&lt;SymbolRegular&gt;</c> and falls back to a plain circle when
/// a name is not found, so a wrong guess is a plain icon rather than a crash. A test makes sure every symbol the catalogues use has a mapping.
/// </summary>
public static class PerchSymbols
{
    public const string Fallback = "Circle24";

    private static readonly Dictionary<string, string> Map = new()
    {
        ["house"] = "Home24", ["sparkles.rectangle.stack"] = "Sparkle24", ["sparkles"] = "Sparkle24", ["slider.horizontal.3"] = "Options24",
        ["slider.horizontal.below.rectangle"] = "Options24", ["computermouse"] = "Cursor24", ["circle.dashed"] = "Circle24", ["keyboard"] = "Keyboard24",
        ["cup.and.saucer"] = "DrinkCoffee24", ["rectangle.dashed"] = "Desktop24", ["person.crop.circle"] = "Camera24", ["cursorarrow.rays"] = "CursorHover24",
        ["pin"] = "Pin24", ["plus.magnifyingglass"] = "ZoomIn24", ["rectangle.3.group"] = "Grid24", ["cursorarrow.motionlines"] = "TopSpeed24",
        ["arrow.up.and.down.circle"] = "ArrowSort24", ["list.bullet.rectangle"] = "TextBulletListSquare24", ["keyboard.badge.eye"] = "KeyboardLayoutFloat24",
        ["text.cursor"] = "TextFont24", ["bolt.horizontal"] = "Flash24", ["bolt"] = "Flash24", ["arrow.triangle.2.circlepath"] = "ArrowSync24",
        ["gearshape"] = "Settings24", ["gearshape.2"] = "Settings24", ["paintpalette"] = "PaintBrush24", ["calendar"] = "Calendar24",
        ["battery.25"] = "Battery224", ["camera"] = "Camera24", ["arrow.left.and.right.righttriangle.left.righttriangle.right"] = "ArrowSwap24",
        ["video"] = "Video24", ["square.on.circle"] = "Window24", ["rectangle.inset.bottomtrailing.filled"] = "Window24", ["bell"] = "AlertOn24",
        ["link"] = "LinkMultiple24", ["externaldrive"] = "HardDrive24", ["circle.lefthalf.filled"] = "WeatherSunny24", ["power"] = "Power24",
        ["doc.text"] = "DocumentText24", ["play.rectangle"] = "PlayCircle24", ["moon"] = "WeatherMoon24", ["command"] = "KeyboardShift24",
        ["speaker.wave.2"] = "Speaker224", ["arrow.left.arrow.right"] = "ArrowSwap24", ["eye.slash"] = "EyeOff24", ["flashlight.on.fill"] = "Flashlight24",
        ["pause.circle"] = "PauseCircle24", ["rectangle.on.rectangle"] = "DualScreen24", ["pencil.tip"] = "Pen24", ["timer"] = "Timer24",
        ["record.circle"] = "Record24", ["lightbulb"] = "Lightbulb24", ["square.stack.3d.up"] = "Grid24", ["clock.arrow.circlepath"] = "History24",
        ["hand.tap"] = "Gesture24", ["menubar.rectangle"] = "Desktop24", ["waveform.path.ecg"] = "HeartPulse24", ["cpu"] = "DeveloperBoard24",
        ["key"] = "Key24", ["photo"] = "Image24", ["arrow.counterclockwise"] = "ArrowReset24", ["app.dashed"] = "AppGeneric24",
        ["circle.lefthalf.striped.horizontal"] = "Color24", ["textformat"] = "TextFont24",
        ["battery.25percent"] = "Battery224", ["rectangle.connected.to.line.below"] = "PlugConnected24", ["circle.circle"] = "Circle24",
        ["speaker.slash"] = "SpeakerMute24", ["list.bullet"] = "TextBulletList24", ["headphones"] = "Headphones24", ["xmark.circle"] = "DismissCircle24",
        ["mic"] = "Mic24", ["text.alignleft"] = "TextAlignJustifyLow24", ["textformat.size"] = "TextFontSize24", ["keyboard.badge.ellipsis"] = "Keyboard24",
        ["stopwatch"] = "Timer24", ["display.2"] = "DualScreen24", ["display"] = "Desktop24", ["sun.max"] = "WeatherSunny24",
    };

    /// <summary>The Fluent icon name for a Mac symbol name (<see cref="Fallback"/> when there is none).</summary>
    public static string Fluent(string symbol) => Map.TryGetValue(symbol, out var name) ? name : Fallback;

    /// <summary>Whether a Mac symbol name has a Windows icon of its own.</summary>
    public static bool Has(string symbol) => Map.ContainsKey(symbol);

    /// <summary>Every Mac symbol name that has a mapping (for tests).</summary>
    public static IReadOnlyCollection<string> Known => Map.Keys;
}
