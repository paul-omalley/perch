using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// Keystrokes: show the keys you press as key caps on screen, and play the sound of a mechanical keyboard as you type. One setting for the whole
// PC (the top-level "keystrokes" section of the config, the Mac's shape: Keystrokes.swift). Everything here is pure, so the rules are tested
// without a screen. Nothing typed is ever kept: a key goes into the model that decides what is showing, and is forgotten when it fades.

/// <summary>What the key caps show.</summary>
[JsonConverter(typeof(CamelEnum<KeystrokeDisplayMode>))]
public enum KeystrokeDisplayMode { All, Shortcuts }

/// <summary>How a key cap is drawn.</summary>
[JsonConverter(typeof(CamelEnum<KeyCapStyle>))]
public enum KeyCapStyle { Retro, Flat, Glass }

[JsonConverter(typeof(CamelEnum<KeyCapSize>))]
public enum KeyCapSize { VerySmall, Small, Medium, Large, ExtraLarge }

[JsonConverter(typeof(CamelEnum<KeyTransition>))]
public enum KeyTransition { Blob, Fade, Slide, Pop, None }

[JsonConverter(typeof(CamelEnum<ScreenPosition>))]
public enum ScreenPosition { TopLeft, TopCenter, TopRight, CenterLeft, Center, CenterRight, BottomLeft, BottomCenter, BottomRight }

[JsonConverter(typeof(CamelEnum<KeystrokeScreens>))]
public enum KeystrokeScreens { Pointer, Main, All }

public static class KeystrokeEnums
{
    /// <summary>The width of a one-unit key, in device independent units.</summary>
    public static double KeyWidth(this KeyCapSize s) => s switch { KeyCapSize.VerySmall => 34, KeyCapSize.Small => 46, KeyCapSize.Medium => 62, KeyCapSize.Large => 84, _ => 112 };

    public static string Title(this KeyCapSize s) => s switch { KeyCapSize.VerySmall => "Very small", KeyCapSize.Small => "Small", KeyCapSize.Medium => "Medium", KeyCapSize.Large => "Large", _ => "Extra large" };

    public static string Title(this KeyTransition t) => t switch { KeyTransition.Blob => "Blob", KeyTransition.Fade => "Fade", KeyTransition.Slide => "Slide", KeyTransition.Pop => "Pop", _ => "None" };

    public static string Title(this ScreenPosition p) => p switch
    {
        ScreenPosition.TopLeft => "Top left", ScreenPosition.TopCenter => "Top centre", ScreenPosition.TopRight => "Top right",
        ScreenPosition.CenterLeft => "Left", ScreenPosition.Center => "Centre", ScreenPosition.CenterRight => "Right",
        ScreenPosition.BottomLeft => "Bottom left", ScreenPosition.BottomCenter => "Bottom centre", _ => "Bottom right",
    };

    /// <summary>-1 left, 0 middle, 1 right.</summary>
    public static int Horizontal(this ScreenPosition p) => p switch
    {
        ScreenPosition.TopLeft or ScreenPosition.CenterLeft or ScreenPosition.BottomLeft => -1,
        ScreenPosition.TopRight or ScreenPosition.CenterRight or ScreenPosition.BottomRight => 1,
        _ => 0,
    };

    /// <summary>-1 bottom, 0 middle, 1 top.</summary>
    public static int Vertical(this ScreenPosition p) => p switch
    {
        ScreenPosition.TopLeft or ScreenPosition.TopCenter or ScreenPosition.TopRight => 1,
        ScreenPosition.BottomLeft or ScreenPosition.BottomCenter or ScreenPosition.BottomRight => -1,
        _ => 0,
    };
}

public sealed class KeystrokeSettings
{
    /// <summary>Keystrokes is on: keys are watched, and shown and/or heard as the two switches below say.</summary>
    public bool Enabled { get; set; }
    public bool ShowKeys { get; set; } = true;
    public KeystrokeDisplayMode DisplayMode { get; set; } = KeystrokeDisplayMode.All;
    public KeyCapStyle Style { get; set; } = KeyCapStyle.Retro;
    public KeyCapSize Size { get; set; } = KeyCapSize.Medium;
    public KeyTransition Transition { get; set; } = KeyTransition.Blob;
    /// <summary>How long the last key stays on screen, in seconds.</summary>
    public double Duration { get; set; } = 1.0;
    public RGBA KeyColor { get; set; } = new(0.24, 0.40, 0.92);
    /// <summary>Modifier keys use the system accent colour (else <see cref="ModifierColor"/>).</summary>
    public bool ModifierUsesAccent { get; set; } = true;
    public RGBA ModifierColor { get; set; } = new(0.30, 0.65, 0.25);
    public bool EscapeUsesAccent { get; set; } = true;
    public RGBA EscapeColor { get; set; } = new(0.30, 0.65, 0.25);
    public RGBA BorderColor { get; set; } = new(0.90, 0.90, 0.92);
    /// <summary>0.3 to 1.</summary>
    public double Opacity { get; set; } = 0.91;
    public ScreenPosition Position { get; set; } = ScreenPosition.BottomCenter;
    public KeystrokeScreens Screens { get; set; } = KeystrokeScreens.Pointer;
    /// <summary>Space between key caps.</summary>
    public double Spacing { get; set; } = 6;
    /// <summary>The Mac's shortcut that turns Keystrokes on and off. Kept so it survives; Windows turns it on and off from the tray and any button.</summary>
    public int? ToggleKeyCode { get; set; }
    public List<string> ToggleModifiers { get; set; } = new();
    public bool SoundEnabled { get; set; }
    /// <summary>The folder name of a keyboard sound pack.</summary>
    public string SoundPack { get; set; } = "Cream";
    /// <summary>0 to 1.</summary>
    public double SoundVolume { get; set; } = 0.6;
    /// <summary>Play the sound of a key coming back up too.</summary>
    public bool KeyUpSounds { get; set; } = true;
    /// <summary>How far the sound of a key moves toward its side of the keyboard, 0 (all in the middle) to 1.</summary>
    public double SoundSpread { get; set; } = 0.5;
    /// <summary>Ring a typewriter bell instead of the usual sound when Return (or Enter) is pressed, like Klack's "Play ding sound on return key".</summary>
    public bool ReturnBell { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public KeystrokeSettings Clone() => PointerConfig.Roundtrip(this);

    /// <summary>
    /// These settings with Keystrokes switched on. If neither key caps nor sounds are on (each was switched off on its own, from a Stream Deck
    /// for example), both come back on, so turning Keystrokes on always shows or plays something. If one of them is still on, nothing else changes:
    /// someone who keeps the sounds off to have silent key caps does not get them back.
    /// </summary>
    public KeystrokeSettings SwitchedOn()
    {
        var s = Clone();
        s.Enabled = true;
        if (!s.ShowKeys && !s.SoundEnabled) { s.ShowKeys = true; s.SoundEnabled = true; }
        return s;
    }

    /// <summary>The same settings held inside the ranges the controls allow, so a hand-edited file cannot draw nonsense.</summary>
    public KeystrokeSettings Clamped()
    {
        var s = Clone();
        s.Duration = Math.Clamp(Duration, 0.3, 5);
        s.Opacity = Math.Clamp(Opacity, 0.3, 1);
        s.Spacing = Math.Clamp(Spacing, 0, 40);
        s.SoundVolume = Math.Clamp(SoundVolume, 0, 1);
        s.SoundSpread = Math.Clamp(SoundSpread, 0, 1);
        return s;
    }

    /// <summary>Named colours for the key caps, as the colour menu's choices.</summary>
    public static readonly (string Name, RGBA Value)[] ColorPresets =
    {
        ("Azure Blue", new RGBA(0.24, 0.40, 0.92)), ("Graphite", new RGBA(0.30, 0.31, 0.34)), ("Ruby", new RGBA(0.80, 0.16, 0.22)),
        ("Amber", new RGBA(0.95, 0.62, 0.10)), ("Emerald", new RGBA(0.13, 0.62, 0.40)), ("Violet", new RGBA(0.52, 0.30, 0.86)),
        ("Chalk", new RGBA(0.90, 0.90, 0.92)), ("Midnight", new RGBA(0.08, 0.09, 0.12)),
    };
}

// ---- The key caps

public enum KeyCapKind { Regular, Modifier, Escape }

/// <summary>One key as it is drawn: a symbol, a word, or both.</summary>
public sealed record KeyCap(string Id, string? Symbol, string Title, KeyCapKind Kind = KeyCapKind.Regular, double Width = 1);

/// <summary>What is showing, and a counter that goes up each time a new press starts one (so the drawing knows to animate it in).</summary>
public sealed record KeystrokeDisplay(IReadOnlyList<KeyCap> Caps, int Generation);

/// <summary>Windows virtual-key codes to key caps. Modifiers are normalised first (left and right shift are one "shift").</summary>
public static class KeyCaps
{
    public const int Shift = 0x10, Ctrl = 0x11, Alt = 0x12, Win = 0x5B, Escape = 0x1B, CapsLock = 0x14;

    /// <summary>The one code a modifier goes by, whichever side it is on; the code itself for anything else.</summary>
    public static int Normalize(int vk) => vk switch
    {
        0x10 or 0xA0 or 0xA1 => Shift,
        0x11 or 0xA2 or 0xA3 => Ctrl,
        0x12 or 0xA4 or 0xA5 => Alt,
        0x5B or 0x5C => Win,
        _ => vk,
    };

    public static bool IsModifier(int vk) => Normalize(vk) is Shift or Ctrl or Alt or Win;

    /// <summary>Whether a key makes a shortcut when it is held with another key: Ctrl, Alt or the Windows key (Shift alone is typing).</summary>
    public static bool IsShortcutModifier(int vk) => Normalize(vk) is Ctrl or Alt or Win;

    /// <summary>The order modifiers are drawn in: ctrl, alt, shift, win.</summary>
    public static int ModifierOrder(int vk) => Normalize(vk) switch { Ctrl => 1, Alt => 2, Shift => 3, Win => 4, _ => 9 };

    public static KeyCap? ModifierCap(int vk) => Normalize(vk) switch
    {
        Ctrl => new KeyCap("ctrl", "⌃", "ctrl", KeyCapKind.Modifier, 1.7),
        Alt => new KeyCap("alt", "⌥", "alt", KeyCapKind.Modifier, 1.7),
        Shift => new KeyCap("shift", "⇧", "shift", KeyCapKind.Modifier, 1.7),
        Win => new KeyCap("win", "⊞", "win", KeyCapKind.Modifier, 1.7),
        _ => null,
    };

    private static readonly Dictionary<int, (string? Symbol, string Title, double Width)> Special = new()
    {
        [0x0D] = ("⏎", "enter", 1.9), [0x09] = ("⇥", "tab", 1.6), [0x20] = (null, "space", 3.4), [0x08] = ("⌫", "backspace", 2.3), [0x2E] = ("⌦", "del", 1.3),
        [0x1B] = ("⎋", "esc", 1.3), [0x14] = ("⇪", "caps lock", 1.9),
        [0x25] = ("←", "", 1), [0x27] = ("→", "", 1), [0x28] = ("↓", "", 1), [0x26] = ("↑", "", 1),
        [0x24] = ("↖", "home", 1.3), [0x23] = ("↘", "end", 1.3), [0x21] = ("⇞", "pg up", 1.3), [0x22] = ("⇟", "pg dn", 1.3),
        [0x2D] = (null, "ins", 1.2), [0x2C] = (null, "prt sc", 1.4), [0x13] = (null, "pause", 1.4), [0x91] = (null, "scroll", 1.4), [0x90] = (null, "num lock", 1.7),
        [0x5D] = (null, "menu", 1.3),
    };

    private static readonly Dictionary<int, string> Keypad = new()
    {
        [0x60] = "0", [0x61] = "1", [0x62] = "2", [0x63] = "3", [0x64] = "4", [0x65] = "5", [0x66] = "6", [0x67] = "7", [0x68] = "8", [0x69] = "9",
        [0x6A] = "*", [0x6B] = "+", [0x6D] = "-", [0x6E] = ".", [0x6F] = "/",
    };

    /// <summary>The cap for a key that is not a modifier. <paramref name="characters"/> is what the key types on the current layout, ignoring modifiers.</summary>
    public static KeyCap Cap(int vk, string? characters)
    {
        if (Special.TryGetValue(vk, out var s)) return new KeyCap("k" + vk, s.Symbol, s.Title, vk == Escape ? KeyCapKind.Escape : KeyCapKind.Regular, s.Width);
        if (vk is >= 0x70 and <= 0x87) return new KeyCap("k" + vk, null, "F" + (vk - 0x6F), KeyCapKind.Regular, 1.2);
        if (Keypad.TryGetValue(vk, out var pad)) return new KeyCap("k" + vk, null, pad, KeyCapKind.Regular, 1);
        var text = (characters ?? "").Trim().ToUpperInvariant();
        if (text.Length > 0 && !char.IsControl(text[0])) return new KeyCap("k" + vk, null, text[..1]);
        return new KeyCap("k" + vk, null, "key " + vk, KeyCapKind.Regular, 1.6);
    }
}

/// <summary>Follows the keys and says what should be on screen. Time is passed in, so every rule is tested.</summary>
public sealed class KeystrokeModel
{
    public KeystrokeDisplayMode Mode { get; set; } = KeystrokeDisplayMode.All;
    public double Duration { get; set; } = 1;

    private readonly List<int> held = new();
    private IReadOnlyList<KeyCap> combo = Array.Empty<KeyCap>();
    private double comboTime = -1e9;
    private bool comboHasKey;
    private int generation;

    private List<KeyCap> ModifierCaps() =>
        held.OrderBy(KeyCaps.ModifierOrder).Select(KeyCaps.ModifierCap).Where(c => c != null).Select(c => c!).DistinctBy(c => c.Id).ToList();

    public IReadOnlyList<int> HeldModifiers => held;

    /// <summary>A key that is not a modifier went down. <paramref name="isRepeat"/> is a held key repeating: it keeps the cap showing without animating it again.</summary>
    public void KeyDown(int vk, string? characters, double now, bool isRepeat = false)
    {
        if (KeyCaps.IsModifier(vk)) return;
        if (Mode == KeystrokeDisplayMode.Shortcuts && !held.Any(KeyCaps.IsShortcutModifier)) return;
        var caps = ModifierCaps();
        caps.Add(KeyCaps.Cap(vk, characters));
        if (!isRepeat || !caps.SequenceEqual(combo)) generation++;
        combo = caps; comboTime = now; comboHasKey = true;
    }

    /// <summary>A modifier key went down or up.</summary>
    public void Modifier(int vk, bool down, double now)
    {
        var code = KeyCaps.Normalize(vk);
        if (!KeyCaps.IsModifier(code)) return;
        if (down)
        {
            if (held.Contains(code)) return;
            held.Add(code);
            if (Mode != KeystrokeDisplayMode.All) return;
            combo = ModifierCaps(); comboTime = now; comboHasKey = false; generation++;
        }
        else
        {
            held.Remove(code);
            if (Mode != KeystrokeDisplayMode.All) return;
            if (comboHasKey) return;                                  // a shortcut stays up until its time is over
            var remaining = ModifierCaps();
            if (remaining.Count > 0) combo = remaining;               // the last one let go lingers for the duration
            comboTime = now;
        }
    }

    /// <summary>Forget everything shown (Keystrokes was turned off, or the keyboard changed under us).</summary>
    public void Reset() { held.Clear(); combo = Array.Empty<KeyCap>(); comboTime = -1e9; comboHasKey = false; }

    private bool Live => !comboHasKey && held.Count > 0 && Mode == KeystrokeDisplayMode.All;     // modifiers held on their own stay up while held

    /// <summary>What to show now, or null for nothing.</summary>
    public KeystrokeDisplay? Display(double now)
    {
        if (combo.Count == 0) return null;
        if (!Live && now - comboTime >= Duration) return null;
        return new KeystrokeDisplay(combo, generation);
    }

    /// <summary>Seconds until what is showing goes away, or null when it stays (modifiers held) or nothing shows.</summary>
    public double? TimeLeft(double now)
    {
        if (combo.Count == 0 || Live) return null;
        var left = Duration - (now - comboTime);
        return left > 0 ? left : null;
    }
}

// ---- Keyboard sounds

/// <summary>
/// Which recording of a keyboard pack a key uses. A pack is a set of numbered key sounds (each with a down and an up); the longest few are the
/// big keys' (space, enter and so on), and the rest are shared out among the other keys, the same way every time.
/// </summary>
public static class KeyboardSoundPacks
{
    public sealed class Pack
    {
        /// <summary>Numbers that have both a down and an up sound.</summary>
        public List<int> Keys { get; set; } = new();
        /// <summary>The longest recordings, most substantial first.</summary>
        public List<int> Large { get; set; } = new();
    }

    /// <summary>The big keys, in the order they take the pack's big recordings: space, enter, backspace, tab, caps lock, shift, right shift, num enter.</summary>
    public static readonly int[] LargeKeys = { 0x20, 0x0D, 0x08, 0x09, 0x14, 0xA0, 0xA1, 0x10 };

    /// <summary>Return and the keypad's Enter (both are VK_RETURN, the keypad one with the extended-key flag): the keys that ring the bell when the typewriter bell is on.</summary>
    public static bool IsReturnKey(int vk) => vk == 0x0D;

    /// <summary>The number of the sound a key uses in a pack, or null for an empty pack.</summary>
    public static int? Sound(int vk, Pack pack)
    {
        if (pack.Keys.Count == 0) return null;
        var slot = Array.IndexOf(LargeKeys, vk);
        if (slot >= 0 && pack.Large.Count > 0) return pack.Large[slot % pack.Large.Count];
        var ordinary = pack.Keys.Where(k => !pack.Large.Contains(k) && k < 1000).ToList();
        var pool = ordinary.Count == 0 ? pack.Keys : ordinary;
        var hash = unchecked((uint)(vk * 2654435761u)) & 0x7fffffff;
        return pool[(int)(hash % (uint)pool.Count)];
    }

    private static readonly string[] Rows = { "`1234567890-=", "QWERTYUIOP[]\\", "ASDFGHJKL;'", "ZXCVBNM,./" };

    /// <summary>Where a key sits across the keyboard, 0 (left) to 1 (right), for panning its sound. Approximate for a US layout.</summary>
    public static double HorizontalPosition(int vk)
    {
        if (vk == 0x20) return 0.45;
        var ch = vk switch
        {
            >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A => (char)vk,
            0xC0 => '`', 0xBD => '-', 0xBB => '=', 0xDB => '[', 0xDD => ']', 0xDC => '\\', 0xBA => ';', 0xDE => '\'', 0xBC => ',', 0xBE => '.', 0xBF => '/',
            _ => '\0',
        };
        if (ch != '\0')
            foreach (var row in Rows)
            {
                var i = row.IndexOf(ch);
                if (i >= 0) return (double)i / Math.Max(row.Length - 1, 1);
            }
        return vk switch
        {
            0x08 or 0x0D or 0xA1 or 0xA3 or 0xA5 or 0x5C or 0x27 => 0.97,
            0x09 or 0x14 or 0xA0 or 0xA2 or 0xA4 or 0x5B or 0x1B => 0.03,
            0x25 => 0.88, 0x28 => 0.93, _ => 0.5,
        };
    }

    /// <summary>The stereo position (-1 left to 1 right) of a key's sound, narrowed by the spread setting.</summary>
    public static double Pan(int vk, double spread) => (HorizontalPosition(vk) - 0.5) * 2 * Math.Clamp(spread, 0, 1);
}
