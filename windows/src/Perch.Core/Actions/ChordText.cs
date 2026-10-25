namespace Perch.Core.Actions;

/// <summary>
/// Shortcut text on Windows ("ctrl+alt+t"): building it from the keys a person just pressed, showing it the way Windows people read it, and
/// turning a shortcut that was recorded on a Mac (a key code and modifier names) into the same text. Pure, so it is tested anywhere.
/// </summary>
public static class ChordText
{
    /// <summary>
    /// The text for one key pressed with the modifiers that were held, for example <c>FromKeys(true, true, false, false, 0x54)</c> is "ctrl+alt+t".
    /// Null if the key is a modifier on its own (keep waiting for the real key) or has no name.
    /// </summary>
    public static string? FromKeys(bool ctrl, bool alt, bool shift, bool win, ushort vk)
    {
        if (VirtualKeys.IsModifier(vk)) return null;
        var key = VirtualKeys.NameFor(vk);
        if (key == null) return null;
        var parts = new List<string>();
        if (ctrl) parts.Add("ctrl");
        if (alt) parts.Add("alt");
        if (shift) parts.Add("shift");
        if (win) parts.Add("win");
        parts.Add(key);
        return string.Join("+", parts);
    }

    /// <summary>"ctrl+alt+t" as people read it: "Ctrl + Alt + T". Text that cannot be read as a shortcut is returned as it is.</summary>
    public static string Describe(string? chord)
    {
        if (string.IsNullOrWhiteSpace(chord)) return "";
        var keys = VirtualKeys.ParseChord(chord);
        if (keys == null) return chord.Trim();
        var parts = new List<string>();
        foreach (var vk in keys)
        {
            var name = VirtualKeys.NameFor(vk) ?? "?";
            parts.Add(name switch
            {
                "ctrl" => "Ctrl", "alt" => "Alt", "shift" => "Shift", "win" => "Win",
                "pageup" => "Page Up", "pagedown" => "Page Down", "printscreen" => "Print Screen",
                "plus" => "+", "minus" => "-", "comma" => ",", "period" => ".", "slash" => "/", "grave" => "`", "semicolon" => ";", "quote" => "'",
                "lbracket" => "[", "rbracket" => "]", "backslash" => "\\",
                _ when name.StartsWith("num", StringComparison.Ordinal) && name.Length == 4 => "Num " + name[3],
                _ when name.Length == 1 => name.ToUpperInvariant(),
                _ => char.ToUpperInvariant(name[0]) + name[1..],
            });
        }
        return string.Join(" + ", parts);
    }
}

/// <summary>
/// A keyboard shortcut recorded on a Mac, made to work on Windows. The Mac stores a key code and modifier names; the table that turns a Mac key
/// code into a Windows key lives in Perch.Pointer.Core (<c>MacKeyMap</c>), which sets <see cref="KeyTable"/> when the Pointer feature registers.
/// Command acts as Ctrl (so Command+C is Ctrl+C), Option is Alt and Shift is Shift. Control is Ctrl as well, unless Command is also held, when it
/// becomes the Windows key, so the two never collapse into one. The Mac's Fn key has no Windows counterpart and is ignored.
/// </summary>
public static class MacShortcuts
{
    /// <summary>Mac key code to Windows virtual key, or null for a key Windows has no match for. Set once at start-up.</summary>
    public static Func<int, ushort?>? KeyTable { get; set; }

    /// <summary>The Windows chord text ("ctrl+shift+t") for a Mac shortcut, or null if there is no key, or the key has no Windows match.</summary>
    public static string? ToChordText(int? keyCode, IEnumerable<string>? modifierNames)
    {
        if (keyCode is not { } code || KeyTable?.Invoke(code) is not { } vk) return null;
        var key = VirtualKeys.NameFor(vk);
        if (key == null) return null;
        var names = (modifierNames ?? Array.Empty<string>()).Select(n => n.Trim().ToLowerInvariant()).ToHashSet();
        var command = names.Contains("command");
        var ctrl = command || names.Contains("control");
        var win = command && names.Contains("control");
        var parts = new List<string>();
        if (ctrl) parts.Add("ctrl");
        if (names.Contains("option")) parts.Add("alt");
        if (names.Contains("shift")) parts.Add("shift");
        if (win) parts.Add("win");
        parts.Add(key);
        return string.Join("+", parts);
    }

    /// <summary>The chord text of an action that holds a Mac shortcut (a key code and no Windows text), or null.</summary>
    public static string? ToChordText(Perch.Core.Config.ActionSpec action) =>
        action.Kind == Perch.Core.Config.ActionKinds.Shortcut && string.IsNullOrWhiteSpace(action.Target) ? ToChordText(action.KeyCode, action.Modifiers) : null;
}
