using System.Text;

namespace Perch.Keyboards.Core;

/// <summary>
/// Readable words for RMK native key actions, worded the same as the Mac app (RMKLabels.swift, RMKNames.swift). <see cref="Cap"/> is what goes on a key cap in the
/// drawing, <see cref="Name"/> a one-line name for lists and tooltips ("Layer 1 (hold)", "Hold: Shift, tap: A", "Tap dance 4"), <see cref="Describe"/> a sentence for the
/// key inspector. Basic keys reuse the names Perch already has for QMK keycodes (a HID usage is the same number as the basic keycode).
/// </summary>
public static class RmkLabels
{
    private static readonly Dictionary<string, (string Cap, string Long)> ConsumerNames = new()
    {
        ["No"] = ("", "No consumer key"), ["SnapShot"] = ("Snap", "Snapshot"), ["BrightnessUp"] = ("Bri +", "Brightness up"), ["BrightnessDown"] = ("Bri −", "Brightness down"),
        ["Play"] = ("Play", "Play"), ["Pause"] = ("Pause", "Pause"), ["Record"] = ("Rec", "Record"), ["FastForward"] = ("FF", "Fast forward"), ["Rewind"] = ("Rew", "Rewind"),
        ["NextTrack"] = ("Next", "Next track"), ["PrevTrack"] = ("Prev", "Previous track"), ["StopPlay"] = ("Stop", "Stop"), ["Eject"] = ("Eject", "Eject"),
        ["RandomPlay"] = ("Shuffle", "Random play"), ["Repeat"] = ("Repeat", "Repeat (media)"), ["StopEject"] = ("Stop/Ej", "Stop and eject"), ["PlayPause"] = ("Play", "Play / Pause"),
        ["Mute"] = ("Mute", "Mute"), ["VolumeIncrement"] = ("Vol +", "Volume up"), ["VolumeDecrement"] = ("Vol −", "Volume down"), ["Reserved"] = ("Rsvd", "Reserved consumer key"),
        ["Email"] = ("Mail", "Mail"), ["Calculator"] = ("Calc", "Calculator"), ["LocalBrowser"] = ("My PC", "Local browser / My computer"), ["Lock"] = ("Lock", "Lock the screen"),
        ["ControlPanel"] = ("Ctrl Pnl", "Control panel"), ["Assistant"] = ("Assist", "Assistant"), ["New"] = ("New", "New"), ["Open"] = ("Open", "Open"), ["Close"] = ("Close", "Close"),
        ["Exit"] = ("Exit", "Exit"), ["Maximize"] = ("Max", "Maximise"), ["Minimize"] = ("Min", "Minimise"), ["Save"] = ("Save", "Save"), ["Print"] = ("Print", "Print"),
        ["Properties"] = ("Props", "Properties"), ["Undo"] = ("Undo", "Undo"), ["Copy"] = ("Copy", "Copy"), ["Cut"] = ("Cut", "Cut"), ["Paste"] = ("Paste", "Paste"),
        ["SelectAll"] = ("Sel All", "Select all"), ["Find"] = ("Find", "Find"), ["Search"] = ("Search", "Web search"), ["Home"] = ("Web", "Web home"), ["Back"] = ("Back", "Web back"),
        ["Forward"] = ("Fwd", "Web forward"), ["Stop"] = ("Stop", "Web stop"), ["Refresh"] = ("Reload", "Web refresh"), ["Bookmarks"] = ("Fav", "Bookmarks"),
        ["NextKeyboardLayoutSelect"] = ("Next Lang", "Next keyboard layout"), ["DesktopShowAllWindows"] = ("Mission", "Show all windows (Mission Control)"),
        ["AcSoftKeyLeft"] = ("Launch", "Launchpad"),
    };

    private static readonly Dictionary<string, (string Cap, string Long)> SystemNames = new()
    {
        ["No"] = ("", "No system key"), ["PowerDown"] = ("Power", "System power down"), ["Sleep"] = ("Sleep", "System sleep"), ["WakeUp"] = ("Wake", "System wake up"),
        ["Restart"] = ("Restart", "System restart"),
    };

    private static readonly Dictionary<string, (string Cap, string Long)> LightNames = new()
    {
        ["BacklightOn"] = ("BL On", "Backlight on"), ["BacklightOff"] = ("BL Off", "Backlight off"), ["BacklightToggle"] = ("BL Tog", "Backlight toggle"),
        ["BacklightDown"] = ("BL −", "Backlight down"), ["BacklightUp"] = ("BL +", "Backlight up"), ["BacklightStep"] = ("BL Step", "Backlight step"),
        ["BacklightToggleBreathing"] = ("BL Breath", "Backlight breathing"), ["RgbTog"] = ("RGB Tog", "RGB lighting toggle"),
        ["RgbModeForward"] = ("RGB Mode +", "RGB next mode"), ["RgbModeReverse"] = ("RGB Mode −", "RGB previous mode"),
        ["RgbHui"] = ("Hue +", "RGB hue up"), ["RgbHud"] = ("Hue −", "RGB hue down"), ["RgbSai"] = ("Sat +", "RGB saturation up"), ["RgbSad"] = ("Sat −", "RGB saturation down"),
        ["RgbVai"] = ("Val +", "RGB brightness up"), ["RgbVad"] = ("Val −", "RGB brightness down"), ["RgbSpi"] = ("Speed +", "RGB effect speed up"), ["RgbSpd"] = ("Speed −", "RGB effect speed down"),
        ["RgbModePlain"] = ("RGB Plain", "RGB plain colour"), ["RgbModeBreathe"] = ("RGB Breathe", "RGB breathing"), ["RgbModeRainbow"] = ("RGB Rainbow", "RGB rainbow"),
        ["RgbModeSwirl"] = ("RGB Swirl", "RGB swirl"), ["RgbModeSnake"] = ("RGB Snake", "RGB snake"), ["RgbModeKnight"] = ("RGB Knight", "RGB knight"),
        ["RgbModeXmas"] = ("RGB Xmas", "RGB Christmas"), ["RgbModeGradient"] = ("RGB Gradient", "RGB gradient"), ["RgbModeRgbtest"] = ("RGB Test", "RGB test pattern"),
        ["RgbModeTwinkle"] = ("RGB Twinkle", "RGB twinkle"),
    };

    private static readonly Dictionary<string, (string Cap, string Long)> ControlNames = new()
    {
        ["Bootloader"] = ("Boot", "Reset to the bootloader"), ["Reboot"] = ("Reboot", "Reboot the keyboard"), ["DebugToggle"] = ("Debug", "Toggle debug"),
        ["ClearEeprom"] = ("Clr EEPROM", "Clear the stored settings"), ["OutputAuto"] = ("Out Auto", "Choose the output (USB or Bluetooth) automatically"),
        ["OutputUsb"] = ("Out USB", "Send keys over USB"), ["OutputBluetooth"] = ("Out BT", "Send keys over Bluetooth"), ["ComboOn"] = ("Combo On", "Turn combos on"),
        ["ComboOff"] = ("Combo Off", "Turn combos off"), ["ComboToggle"] = ("Combo Tog", "Toggle combos"), ["CapsWordToggle"] = ("Caps Word", "Toggle Caps Word"),
    };

    /// <summary>"KbVolumeUp" as "Kb Volume Up", "International1" as "International 1".</summary>
    public static string Spaced(string name)
    {
        var sb = new StringBuilder();
        char? previous = null;
        foreach (var c in name)
        {
            if (previous is char p && ((char.IsUpper(c) && (char.IsLower(p) || char.IsDigit(p))) || (char.IsDigit(c) && char.IsLetter(p)))) sb.Append(' ');
            sb.Append(c);
            previous = c;
        }
        return sb.ToString();
    }

    private static (string Cap, string Long) Pair(Dictionary<string, (string Cap, string Long)> table, string name) =>
        table.TryGetValue(name, out var p) ? p : (Spaced(name), Spaced(name));

    // ---- keys and modifiers

    /// <summary>The modifiers on a key cap: "Ctrl+Shift", "RShift", "Ctrl+RShift" (symbols on a Mac). Empty for none.</summary>
    public static string ModsCap(byte mods, KeyNaming naming = KeyNaming.Windows)
    {
        var left = (mods & 0x0F) == 0 ? "" : QmkKeycode.ModsText((KeyMods)(mods & 0x0F), naming);
        var right = (mods & 0xF0) == 0 ? "" : QmkKeycode.ModsText((KeyMods)((mods >> 4) & 0x0F) | KeyMods.Right, naming);
        if (left.Length == 0 || right.Length == 0) return left + right;
        return naming == KeyNaming.Mac ? left + " " + right : left + "+" + right;
    }

    /// <summary>"Shift", "Ctrl + Shift", "Right Alt": the modifiers in words for a sentence.</summary>
    public static string Words(byte mods, KeyNaming naming = KeyNaming.Windows)
    {
        var l = mods & 0x0F;
        var r = mods >> 4;
        IEnumerable<string> Side(int bits, string prefix)
        {
            if ((bits & 1) != 0) yield return prefix + (naming == KeyNaming.Mac ? "Control" : "Ctrl");
            if ((bits & 2) != 0) yield return prefix + "Shift";
            if ((bits & 4) != 0) yield return prefix + (naming == KeyNaming.Mac ? "Option" : "Alt");
            if ((bits & 8) != 0) yield return prefix + (naming == KeyNaming.Mac ? "Command" : "Win");
        }
        var parts = Side(l, r != 0 ? "Left " : "").Concat(Side(r, "Right ")).ToList();
        return parts.Count == 0 ? "no modifier" : string.Join(" + ", parts);
    }

    /// <summary>A HID usage's cap and long name: Perch's own name for the same basic keycode, or the firmware's name spaced out.</summary>
    public static (KeyLabel Label, string Long) HidText(byte hid, KeyNaming naming = KeyNaming.Windows)
    {
        var label = QmkKeycode.Label(hid, null, naming);
        var name = RmkNotation.HidName(hid);
        if (label.Kind == KeyKind.Unknown || label.Main.StartsWith("0x", StringComparison.Ordinal)) return (new KeyLabel(Spaced(name), KeyKind.Basic), Spaced(name));
        var detail = QmkKeycode.Detail(hid, null, naming);
        return (label, detail.StartsWith("Keycode 0x", StringComparison.Ordinal) ? Spaced(name) : detail);
    }

    public static (KeyLabel Label, string Long) KeyText(RmkKey key, KeyNaming naming = KeyNaming.Windows)
    {
        switch (key.Kind)
        {
            case RmkKeyKind.Hid: return HidText((byte)key.Value, naming);
            case RmkKeyKind.Consumer:
            {
                var p = Pair(ConsumerNames, RmkTables.Consumer.First(c => c.Value == key.Value).Name);
                return (new KeyLabel(p.Cap, KeyKind.Media), p.Long);
            }
            default:
            {
                var p = Pair(SystemNames, RmkTables.System.First(c => c.Value == key.Value).Name);
                return (new KeyLabel(p.Cap, KeyKind.System), p.Long);
            }
        }
    }

    private static (string Cap, string Long) Light(int index) => Pair(LightNames, RmkTables.Light[index]);
    private static (string Cap, string Long) Control(int index) => Pair(ControlNames, RmkTables.KeyboardControl[index]);
    private static (string Cap, string Long) Special(int index) => index == RmkAction.SpecialRepeat ? ("Repeat", "Repeat key") : ("Esc `", "Grave / Escape");

    // ---- the key cap

    public static KeyLabel Cap(RmkKeyAction a, KeyNaming naming = KeyNaming.Windows)
    {
        switch (a.Kind)
        {
            case RmkKeyActionKind.No: return new KeyLabel("", KeyKind.None);
            case RmkKeyActionKind.Transparent: return new KeyLabel("▽", KeyKind.Transparent);
            case RmkKeyActionKind.Single: return Cap(a.Action!, naming);
            case RmkKeyActionKind.Tap: { var l = Cap(a.Action!, naming); return new KeyLabel(l.Main, l.Sub ?? "tap", l.Kind); }
            case RmkKeyActionKind.Morse: return new KeyLabel($"TD {a.MorseIndex}", KeyKind.TapDance);
            case RmkKeyActionKind.Raw: return new KeyLabel("Native", $"{a.RawBytes?.Length ?? 0} B", KeyKind.Custom);
            default:
            {
                var tap = Cap(a.Action!, naming);
                var hold = a.Hold!;
                string h;
                var kind = KeyKind.ModTap;
                switch (hold.Kind)
                {
                    case RmkActionKind.Modifier: h = ModsCap(hold.Mods, naming); break;
                    case RmkActionKind.LayerOn: h = $"L{hold.Number}"; kind = KeyKind.LayerTap; break;
                    default: h = Cap(hold, naming).Main; break;
                }
                return new KeyLabel(tap.Main.Length == 0 ? h : tap.Main, tap.Main.Length == 0 ? null : h, kind);
            }
        }
    }

    public static KeyLabel Cap(RmkAction a, KeyNaming naming = KeyNaming.Windows)
    {
        string Joined(byte mods, string main)
        {
            var t = ModsCap(mods, naming);
            return naming == KeyNaming.Mac || t.Length == 0 ? t + main : t + "+" + main;
        }
        switch (a.Kind)
        {
            case RmkActionKind.No: return new KeyLabel("", KeyKind.None);
            case RmkActionKind.Key: return KeyText(a.Key, naming).Label;
            case RmkActionKind.Modifier: return new KeyLabel(ModsCap(a.Mods, naming), KeyKind.Modifier);
            case RmkActionKind.KeyWithModifier: return new KeyLabel(Joined(a.Mods, HidText(a.Hid, naming).Label.Main), KeyKind.Wrapped);
            case RmkActionKind.LayerOn: return new KeyLabel($"MO {a.Number}", KeyKind.Layer);
            case RmkActionKind.LayerOnWithModifier: return new KeyLabel($"LM {a.Number}", ModsCap(a.Mods, naming), KeyKind.LayerMod);
            case RmkActionKind.LayerOff: return new KeyLabel($"Off {a.Number}", KeyKind.Layer);
            case RmkActionKind.LayerToggle: return new KeyLabel($"TG {a.Number}", KeyKind.Layer);
            case RmkActionKind.DefaultLayer: return new KeyLabel($"DF {a.Number}", KeyKind.Layer);
            case RmkActionKind.LayerToggleOnly: return new KeyLabel($"TO {a.Number}", KeyKind.Layer);
            case RmkActionKind.TriLayerLower: return new KeyLabel("Lower", KeyKind.Quantum);
            case RmkActionKind.TriLayerUpper: return new KeyLabel("Upper", KeyKind.Quantum);
            case RmkActionKind.TriggerMacro: return new KeyLabel($"M{a.Number}", KeyKind.Macro);
            case RmkActionKind.OneShotLayer: return new KeyLabel($"OSL {a.Number}", KeyKind.Layer);
            case RmkActionKind.OneShotModifier: return new KeyLabel("OS " + ModsCap(a.Mods, naming), KeyKind.OneShotMod);
            case RmkActionKind.OneShotKey: return new KeyLabel(HidText(a.Hid, naming).Label.Main, "one shot", KeyKind.OneShotMod);
            case RmkActionKind.Light: return new KeyLabel(Light(a.Index).Cap, KeyKind.Lighting);
            case RmkActionKind.KeyboardControl: return new KeyLabel(Control(a.Index).Cap, KeyKind.Quantum);
            case RmkActionKind.Special: return new KeyLabel(Special(a.Index).Cap, KeyKind.Quantum);
            case RmkActionKind.PersistentDefaultLayer: return new KeyLabel($"DF {a.Number}", "kept", KeyKind.Layer);
            default:
                if (RmkUniversalSymbols.Find(a.Number) is { } u) return new KeyLabel(u.Glyph, "Universal", KeyKind.Custom);
                return new KeyLabel($"User {a.Number}", KeyKind.Custom);
        }
    }

    /// <summary>The cap for a payload read from the keyboard: the decoded key action, or "Native" with the byte count when Perch does not know the bytes.</summary>
    public static KeyLabel CapFor(byte[] payload, KeyNaming naming = KeyNaming.Windows) =>
        RmkCodec.Decode(payload) is { } a ? Cap(a, naming) : new KeyLabel("Native", $"{payload.Length} B", KeyKind.Custom);

    public static string NameFor(byte[] payload, KeyNaming naming = KeyNaming.Windows) =>
        RmkCodec.Decode(payload) is { } a ? Name(a, naming) : $"Native action, {payload.Length} bytes";

    public static string DescribeFor(byte[] payload, KeyNaming naming = KeyNaming.Windows) =>
        RmkCodec.Decode(payload) is { } a ? Describe(a, naming)
            : "A native action of this keyboard's firmware (RMK) that Perch cannot read yet. Its bytes are " + string.Join(" ", payload.Select(b => b.ToString("x2"))) + ". It is kept exactly as it is.";

    // ---- one line

    public static string Name(RmkKeyAction a, KeyNaming naming = KeyNaming.Windows) => a.Kind switch
    {
        RmkKeyActionKind.No => "No action",
        RmkKeyActionKind.Transparent => "Transparent",
        RmkKeyActionKind.Single => Name(a.Action!, naming),
        RmkKeyActionKind.Tap => Name(a.Action!, naming) + " (quick tap)",
        RmkKeyActionKind.TapHold => $"Hold: {Name(a.Hold!, naming)}, tap: {Name(a.Action!, naming)}" + (a.Profile == 0 ? "" : " (own timing)"),
        RmkKeyActionKind.Raw => $"Native action, {a.RawBytes?.Length ?? 0} bytes",
        _ => $"Tap dance {a.MorseIndex}",
    };

    public static string Name(RmkAction a, KeyNaming naming = KeyNaming.Windows)
    {
        switch (a.Kind)
        {
            case RmkActionKind.No: return "No action";
            case RmkActionKind.Key: return KeyText(a.Key, naming).Long;
            case RmkActionKind.Modifier: return Words(a.Mods, naming);
            case RmkActionKind.KeyWithModifier: return Words(a.Mods, naming) + " + " + HidText(a.Hid, naming).Long;
            case RmkActionKind.LayerOn: return $"Layer {a.Number} (hold)";
            case RmkActionKind.LayerOnWithModifier: return $"Layer {a.Number} (hold) with {Words(a.Mods, naming)}";
            case RmkActionKind.LayerOff: return $"Layer {a.Number} off";
            case RmkActionKind.LayerToggle: return $"Layer {a.Number} (toggle)";
            case RmkActionKind.DefaultLayer: return $"Default layer {a.Number}";
            case RmkActionKind.LayerToggleOnly: return $"Layer {a.Number} only";
            case RmkActionKind.TriLayerLower: return "Tri-layer lower";
            case RmkActionKind.TriLayerUpper: return "Tri-layer upper";
            case RmkActionKind.TriggerMacro: return $"Macro {a.Number}";
            case RmkActionKind.OneShotLayer: return $"Layer {a.Number} (one shot)";
            case RmkActionKind.OneShotModifier: return $"{Words(a.Mods, naming)} (one shot)";
            case RmkActionKind.OneShotKey: return $"{HidText(a.Hid, naming).Long} (one shot)";
            case RmkActionKind.Light: return Light(a.Index).Long;
            case RmkActionKind.KeyboardControl: return Control(a.Index).Long;
            case RmkActionKind.Special: return Special(a.Index).Long;
            case RmkActionKind.PersistentDefaultLayer: return $"Default layer {a.Number} (kept after a restart)";
            default:
                return RmkUniversalSymbols.Find(a.Number) is { } u ? $"Universal: {(u.Kind == RmkUniversalKind.Control ? u.Name : u.Glyph)}" : $"User action {a.Number}";
        }
    }

    // ---- a sentence

    public static string Describe(RmkKeyAction a, KeyNaming naming = KeyNaming.Windows) => a.Kind switch
    {
        RmkKeyActionKind.No => "No action: pressing the key does nothing.",
        RmkKeyActionKind.Transparent => "Transparent: uses whatever the layer below has for this key.",
        RmkKeyActionKind.Single => Describe(a.Action!, naming),
        RmkKeyActionKind.Tap => Describe(a.Action!, naming) + " It is sent as a quick tap: it does not wait for the key to be let go.",
        RmkKeyActionKind.TapHold => $"Tap: {Name(a.Action!, naming)}. Hold: {Name(a.Hold!, naming)}." + (a.Profile == 0 ? "" : " Timing: " + ProfileText(new RmkProfile(a.Profile)) + "."),
        RmkKeyActionKind.Raw => DescribeFor(a.RawBytes ?? Array.Empty<byte>(), naming),
        _ => $"Tap dance {a.MorseIndex}: the keyboard's morse entry {a.MorseIndex}, which has its own actions for a tap, a hold, a double tap and a tap then hold (see Combos & More).",
    };

    public static string Describe(RmkAction a, KeyNaming naming = KeyNaming.Windows)
    {
        switch (a.Kind)
        {
            case RmkActionKind.No: return "No action: this part of the key does nothing.";
            case RmkActionKind.Key: return KeyText(a.Key, naming).Long + ".";
            case RmkActionKind.Modifier: return $"Holds {Words(a.Mods, naming)} down.";
            case RmkActionKind.KeyWithModifier: return Name(a, naming) + ", sent together.";
            case RmkActionKind.LayerOn: return $"Layer {a.Number} while the key is held.";
            case RmkActionKind.LayerOnWithModifier: return $"Layer {a.Number} while the key is held, with {Words(a.Mods, naming)} held too.";
            case RmkActionKind.LayerOff: return $"Turns layer {a.Number} off.";
            case RmkActionKind.LayerToggle: return $"Toggles layer {a.Number} on and off.";
            case RmkActionKind.DefaultLayer: return $"Makes layer {a.Number} the default layer until the keyboard restarts.";
            case RmkActionKind.LayerToggleOnly: return $"Turns layer {a.Number} on and every other layer off (the default layer stays).";
            case RmkActionKind.TriLayerLower: return "Tri-layer: the lower layer (with Upper, turns on the third layer).";
            case RmkActionKind.TriLayerUpper: return "Tri-layer: the upper layer (with Lower, turns on the third layer).";
            case RmkActionKind.TriggerMacro: return $"Runs macro {a.Number}.";
            case RmkActionKind.OneShotLayer: return $"Layer {a.Number} for the next key press only.";
            case RmkActionKind.OneShotModifier: return $"{Words(a.Mods, naming)} for the next key press only.";
            case RmkActionKind.OneShotKey: return $"Types {HidText(a.Hid, naming).Long} on the next key press only.";
            case RmkActionKind.Light: return Light(a.Index).Long + ".";
            case RmkActionKind.KeyboardControl: return Control(a.Index).Long + ".";
            case RmkActionKind.Special: return Special(a.Index).Long + ".";
            case RmkActionKind.PersistentDefaultLayer: return $"Makes layer {a.Number} the default layer and keeps that after a restart.";
            default:
                if (RmkUniversalSymbols.Find(a.Number) is not { } u) return $"A user action of the keyboard's firmware (number {a.Number}); Perch does not know what it does.";
                return u.Kind switch
                {
                    RmkUniversalKind.Control => "Universal Symbols: " + u.Detail,
                    RmkUniversalKind.Symbol => $"Universal Symbols: types {u.Glyph} ({u.Name.ToLowerInvariant()}) in the English and the Russian input layout alike.",
                    _ => $"Universal Symbols: types {u.Glyph} in the Russian layout (hold Shift for the capital); does nothing in the English one.",
                };
        }
    }

    /// <summary>"hold after 200 ms, permissive hold, gap 150 ms": only what the profile sets; the rest is the keyboard's default.</summary>
    public static string ProfileText(RmkProfile p)
    {
        var parts = new List<string>();
        if (p.HoldMs is int t) parts.Add($"hold after {t} ms");
        if (p.GapMs is int g) parts.Add($"gap {g} ms");
        switch (p.Mode)
        {
            case RmkMorseMode.Normal: parts.Add("decide by time only"); break;
            case RmkMorseMode.PermissiveHold: parts.Add("permissive hold"); break;
            case RmkMorseMode.HoldOnOtherPress: parts.Add("hold on other press"); break;
        }
        if (p.UnilateralTap is bool u) parts.Add(u ? "same-hand taps count as taps" : "same-hand taps not special");
        if (p.FlowTap is bool f) parts.Add(f ? "flow tap on" : "flow tap off");
        return parts.Count == 0 ? "the keyboard's defaults" : string.Join(", ", parts);
    }

    /// <summary>Cap text in one piece, for a list.</summary>
    public static string Summary(RmkKeyAction a, KeyNaming naming = KeyNaming.Windows)
    {
        var l = Cap(a, naming);
        return l.Sub is { Length: > 0 } s ? l.Main + " " + s : l.Main;
    }

    /// <summary>Does this action restart the keyboard or erase what it holds? It is offered, but only after a confirmation.</summary>
    public static bool IsHazard(RmkAction a) =>
        a.Kind == RmkActionKind.KeyboardControl && RmkTables.KeyboardControl[a.Index] is "Bootloader" or "Reboot" or "ClearEeprom";

    public static bool IsHazard(RmkKeyAction a) => (a.Action is { } x && IsHazard(x)) || (a.Hold is { } y && IsHazard(y));
}
