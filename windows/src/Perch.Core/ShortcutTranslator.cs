using System.Text.Json;
using Perch.Core.Actions;

namespace Perch.Core;

/// <summary>Mac-style shortcuts on Windows. A preference of this PC, never synced.</summary>
public sealed record TranslationSettings
{
    public bool Enabled { get; init; }
    /// <summary>Alt (where Command sits on a Mac keyboard) instead of the Windows key.</summary>
    public bool UseAlt { get; init; }
    /// <summary>The arrows move to the start or end of the line or document, instead of snapping windows.</summary>
    public bool Arrows { get; init; }
    public string Exclude { get; init; } = "mstsc, msrdc, vmconnect, virtualboxvm, vmware-vmx, parsecd";

    /// <summary>Keys the person has changed: "r=ctrl+r, shift+s=none". The left side is the key pressed with Command (and Shift).</summary>
    public string Changes { get; init; } = "";

    public IReadOnlyDictionary<string, string> ChangeMap()
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in Changes.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            if (entry.Split('=', 2, StringSplitOptions.TrimEntries) is [{ Length: > 0 } from, { Length: > 0 } to]) map[from] = to;
        return map;
    }

    /// <summary>Change what one key does. Null puts it back to the built-in behaviour; "none" leaves it to Windows.</summary>
    public TranslationSettings WithChange(string from, string? to)
    {
        var map = new Dictionary<string, string>(ChangeMap(), StringComparer.OrdinalIgnoreCase);
        if (to == null || to.Equals(Builtin(from), StringComparison.OrdinalIgnoreCase)) map.Remove(from); else map[from] = to;
        return this with { Changes = string.Join(", ", map.Select(x => x.Key + "=" + x.Value)) };
    }

    /// <summary>The keys listed for changing even when untouched.</summary>
    public static readonly string[] BuiltinKeys = { "c", "v", "x", "z", "shift+z", "a", "s", "f", "n", "o", "p", "t", "w", "q", "tab", "space" };

    /// <summary>What a key does outside terminals when it has not been changed, or "none".</summary>
    public static string Builtin(string from) => from.ToLowerInvariant() switch
    {
        "shift+z" => "ctrl+y",
        "q" => "alt+f4",
        "tab" => "alt+tab",
        "space" => "win+s",
        var f when f.Replace("shift+", "") is { Length: 1 } k && "cvxzasfnoptw".Contains(k[0]) => "ctrl+" + f,
        _ => "none",
    };

    public bool Excludes(string app) => Exclude.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
        .Any(x => Bare(x).Equals(Bare(app), StringComparison.OrdinalIgnoreCase));

    private static string Bare(string name) => name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? name[..^4] : name;

    public string ToJson() => JsonSerializer.Serialize(this);
    public static TranslationSettings Parse(string json)
    {
        try { return JsonSerializer.Deserialize<TranslationSettings>(json) ?? new(); }
        catch (JsonException) { return new(); }
    }
}

public readonly record struct KeyStroke(ushort Vk, bool Down);

/// <summary>
/// Turns Command-style presses into the Windows shortcut. Fed every real key event by the keyboard hook: null means let it through,
/// otherwise swallow it and send what is returned. Key codes are Windows virtual keys.
/// </summary>
public sealed class ShortcutTranslator
{
    private const ushort Shift = 0x10, Ctrl = 0x11, Alt = 0x12, Tab = 0x09, Space = 0x20, End = 0x23, Home = 0x24,
        Left = 0x25, Up = 0x26, Right = 0x27, Down = 0x28, F4 = 0x73, LShift = 0xA0, RShift = 0xA1, LCtrl = 0xA2, LAlt = 0xA4,
        LWin = 0x5B, RWin = 0x5C,
        Mask = 0xE8;   // an unassigned key, so letting go of Alt or the Windows key afterwards opens no menu

    private static readonly HashSet<ushort> Letters = "CVXZASFNOPTW".Select(c => (ushort)c).ToHashSet();
    private static readonly HashSet<ushort> TerminalLetters = "CVFNTW".Select(c => (ushort)c).ToHashSet();
    private static readonly HashSet<string> Terminals = new(StringComparer.OrdinalIgnoreCase)
    {
        "windowsterminal.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "conhost.exe", "openconsole.exe",
        "wezterm-gui.exe", "alacritty.exe", "warp.exe", "mintty.exe", "wsl.exe", "bash.exe", "ubuntu.exe", "putty.exe",
        "conemu.exe", "conemu64.exe", "tabby.exe", "hyper.exe",
    };

    private readonly HashSet<ushort> swallowed = new();
    private ushort switching;                 // the key holding the app switcher open, or 0

    /// <summary>Let go of anything being held for the person (pause, sleep, the hook being put back).</summary>
    public IReadOnlyList<KeyStroke> Reset()
    {
        swallowed.Clear();
        if (switching == 0) return Array.Empty<KeyStroke>();
        switching = 0;
        return new[] { new KeyStroke(LAlt, false) };
    }

    public IReadOnlyList<KeyStroke>? Handle(ushort vk, bool down, TranslationSettings s, string? app, Func<ushort, bool> isDown)
    {
        if (switching != 0 && vk == switching)
        {
            if (down) return Array.Empty<KeyStroke>();        // the held key repeating
            switching = 0;
            return new[] { new KeyStroke(LAlt, false) };
        }
        if (!down) return swallowed.Remove(vk) ? Array.Empty<KeyStroke>() : null;
        if (switching != 0 || !s.Enabled || app == null || app == "(unknown)" || s.Excludes(app)) return null;

        ushort source = s.UseAlt ? (isDown(LAlt) ? LAlt : (ushort)0) : isDown(LWin) ? LWin : isDown(RWin) ? RWin : (ushort)0;
        // The Command key let go first: the letter still held must not start typing.
        if (source == 0) return swallowed.Contains(vk) ? Array.Empty<KeyStroke>() : null;
        if (isDown(Ctrl)) return null;
        if (s.UseAlt ? isDown(LWin) || isDown(RWin) : isDown(Alt)) return null;
        var shift = isDown(Shift);
        var terminal = Terminals.Contains(app);
        var repeat = swallowed.Contains(vk);

        if (s.Changes.Length > 0 && VirtualKeys.NameFor(vk) is { } name
            && s.ChangeMap().TryGetValue((shift ? "shift+" : "") + name, out var to))
        {
            if (to.Equals("none", StringComparison.OrdinalIgnoreCase)) return null;
            if (VirtualKeys.ParseChord(to) is { } chord && !VirtualKeys.IsModifier(chord[^1]))
            {
                swallowed.Add(vk);
                if (repeat && chord[^1] == F4) return Array.Empty<KeyStroke>();
                // Shift is already down under the finger: leave it if the new shortcut wants it, lift it if not.
                var modifiers = chord[..^1].Where(m => !(shift && m == LShift)).ToArray();
                var sent = Lifted(source, modifiers, chord[^1]);
                if (!shift || chord.Contains(LShift)) return sent;
                return WithoutShift(sent, isDown(RShift) ? RShift : LShift);
            }
        }

        if (vk == Tab)
        {
            if (s.UseAlt) return null;                        // Alt+Tab already switches apps
            swallowed.Add(vk);
            switching = source;
            return new KeyStroke[] { new(Mask, true), new(Mask, false), new(source, false), new(LAlt, true), new(Tab, true), new(Tab, false) };
        }
        if (vk == Space)
        {
            swallowed.Add(vk);
            if (repeat) return Array.Empty<KeyStroke>();
            // Windows+S is Search.
            return s.UseAlt ? Lifted(source, new[] { LWin }, (ushort)'S') : new KeyStroke[] { new('S', true), new('S', false) };
        }
        if (vk == 'Q' && !terminal)
        {
            swallowed.Add(vk);
            if (repeat) return Array.Empty<KeyStroke>();      // holding it must not close window after window
            return s.UseAlt ? new KeyStroke[] { new(F4, true), new(F4, false) } : Lifted(source, new[] { LAlt }, F4);
        }
        if (s.Arrows && vk is Left or Up or Right or Down)
        {
            swallowed.Add(vk);
            var key = vk is Left or Up ? Home : End;
            return Lifted(source, vk is Up or Down ? new[] { LCtrl } : Array.Empty<ushort>(), key);
        }
        if (!Letters.Contains(vk) || (terminal && !TerminalLetters.Contains(vk))) return null;
        swallowed.Add(vk);
        if (terminal) return Lifted(source, shift ? new[] { LCtrl } : new[] { LCtrl, LShift }, vk);   // Ctrl+C alone would interrupt
        if (vk == 'Z' && shift)                               // redo
        {
            return WithoutShift(Lifted(source, new[] { LCtrl }, (ushort)'Y'), isDown(RShift) ? RShift : LShift);
        }
        return Lifted(source, new[] { LCtrl }, vk);
    }

    /// <summary>
    /// Let go of Shift for the chord and press it again. The masking key sits between Shift and Alt at both ends, or Windows would read
    /// Alt+Shift as "change keyboard layout".
    /// </summary>
    private static IReadOnlyList<KeyStroke> WithoutShift(IReadOnlyList<KeyStroke> sent, ushort shift)
    {
        var list = new List<KeyStroke> { new(Mask, true), new(Mask, false), new(shift, false) };
        list.AddRange(sent.Skip(2));
        list.Add(new(shift, true));
        list.Add(new(Mask, true));
        list.Add(new(Mask, false));
        return list;
    }

    /// <summary>Let go of the held key, press the chord, and press the held key again.</summary>
    private static IReadOnlyList<KeyStroke> Lifted(ushort source, ushort[] modifiers, ushort key)
    {
        var list = new List<KeyStroke> { new(Mask, true), new(Mask, false), new(source, false) };
        list.AddRange(modifiers.Select(m => new KeyStroke(m, true)));
        list.Add(new(key, true));
        list.Add(new(key, false));
        list.AddRange(modifiers.Reverse().Select(m => new KeyStroke(m, false)));
        list.Add(new(source, true));
        list.Add(new(Mask, true));
        list.Add(new(Mask, false));
        return list;
    }
}
