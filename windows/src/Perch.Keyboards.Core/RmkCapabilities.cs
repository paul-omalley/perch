namespace Perch.Keyboards.Core;

/// <summary>What a keyboard must support (the capability bits of <c>08 E8 02</c>) before Perch offers or writes a native action.</summary>
public static class RmkCapabilityRules
{
    /// <summary>The bits an action needs: every native action needs bit 0x01; a Universal symbol or layout control 0x02, a Russian letter 0x04, the repeat key 0x80, a morse reference 0x10.</summary>
    public static ErgohavenCapabilities Required(RmkKeyAction action)
    {
        var needs = ErgohavenCapabilities.KeyActions;
        void Add(RmkAction? a)
        {
            if (a == null) return;
            if (a.Kind == RmkActionKind.User && RmkUniversalSymbols.Find(a.Number) is { } u)
                needs |= u.Kind == RmkUniversalKind.RussianLetter ? ErgohavenCapabilities.RussianLetters : ErgohavenCapabilities.UniversalSymbols;
            if (a.Kind == RmkActionKind.Special && a.Index == RmkAction.SpecialRepeat) needs |= ErgohavenCapabilities.RepeatKey;
        }
        switch (action.Kind)
        {
            case RmkKeyActionKind.Single: case RmkKeyActionKind.Tap: Add(action.Action); break;
            case RmkKeyActionKind.TapHold: Add(action.Action); Add(action.Hold); break;
            case RmkKeyActionKind.Morse: needs |= ErgohavenCapabilities.Morse; break;
        }
        return needs;
    }

    public static bool Allows(ErgohavenCapabilities caps, RmkKeyAction action) => (caps & Required(action)) == Required(action);

    /// <summary>A combo's native output needs bit 0x08; a morse entry's native actions need 0x10; a combo layer needs 0x20 (and the action itself, 0x01 and whatever it names).</summary>
    public static ErgohavenCapabilities RequiredForDynamic(bool isCombo, RmkKeyAction action) =>
        Required(action) | (isCombo ? ErgohavenCapabilities.ComboOutput : ErgohavenCapabilities.Morse);
}

/// <summary>What the Native tab of the key picker offers.</summary>
[Flags]
public enum RmkPickerSection
{
    None = 0, UniversalSymbols = 1, LayoutSwitches = 2, RussianLetters = 4, RepeatKey = 8, GraveEscape = 16, TriLayer = 32,
    KeyWithModifiers = 64, TapHold = 128, OneShotKey = 256, LayerWithModifiers = 512, MorseReference = 1024,
}

/// <summary>Which parts of the Native tab a keyboard gets, from its capability word: what the firmware does not support is not shown.</summary>
public static class RmkPicker
{
    public static RmkPickerSection Sections(ErgohavenCapabilities caps, bool allowMorse = true, int morseCount = 0)
    {
        if (!caps.HasFlag(ErgohavenCapabilities.KeyActions)) return RmkPickerSection.None;
        var s = RmkPickerSection.GraveEscape | RmkPickerSection.TriLayer | RmkPickerSection.KeyWithModifiers | RmkPickerSection.TapHold | RmkPickerSection.OneShotKey | RmkPickerSection.LayerWithModifiers;
        if (caps.HasFlag(ErgohavenCapabilities.UniversalSymbols)) s |= RmkPickerSection.UniversalSymbols | RmkPickerSection.LayoutSwitches;
        if (caps.HasFlag(ErgohavenCapabilities.RussianLetters)) s |= RmkPickerSection.RussianLetters;
        if (caps.HasFlag(ErgohavenCapabilities.RepeatKey)) s |= RmkPickerSection.RepeatKey;
        if (allowMorse && caps.HasFlag(ErgohavenCapabilities.Morse) && morseCount > 0) s |= RmkPickerSection.MorseReference;
        return s;
    }

    /// <summary>The kinds of single action the tap and hold halves of a tap-hold can take, for a keyboard with these capabilities.</summary>
    public static IReadOnlyList<string> SubActionKinds(ErgohavenCapabilities caps)
    {
        var kinds = new List<string> { "Key", "Modifier", "Key with modifiers", "Layer (hold)", "Layer (toggle)", "One-shot modifier" };
        if (caps.HasFlag(ErgohavenCapabilities.UniversalSymbols)) kinds.Add("Universal symbol");
        if (caps.HasFlag(ErgohavenCapabilities.RussianLetters)) kinds.Add("Russian letter");
        if (caps.HasFlag(ErgohavenCapabilities.RepeatKey)) kinds.Add("Repeat key");
        kinds.Add("Nothing");
        return kinds;
    }

    /// <summary>The last "Build an action" choice: the firmware's own bytes in hex, for an action Perch has no builder for.</summary>
    public const string RawKind = "Bytes in hex";

    /// <summary>
    /// What typing bytes in hex into the picker means: null (and a reason) if the text is not a whole number of hex pairs, else the action to use. Bytes that are exactly an action
    /// Perch knows give that action (so it is named, checked against the keyboard's capabilities and caught if it restarts or erases the keyboard); any others are sent as they are.
    /// </summary>
    public static (RmkKeyAction? Action, bool Known, string? Problem) ParseRaw(string? text)
    {
        var hex = new string((text ?? "").Where(Uri.IsHexDigit).ToArray());
        if (hex.Length == 0) return (null, false, null);
        if (hex.Length % 2 != 0) return (null, false, "Whole bytes only: two hex digits each.");
        if (hex.Length / 2 > VialErgohaven.MaxPayload) return (null, false, "That is too many bytes for the keyboard to take.");
        var bytes = Convert.FromHexString(hex);
        return RmkCodec.Decode(bytes) is { } known ? (known, true, null) : (RmkKeyAction.FromBytes(bytes), false, null);
    }

    /// <summary>The "Build an action" choices, in the order they are listed.</summary>
    public static IReadOnlyList<string> BuilderKinds(RmkPickerSection sections)
    {
        var kinds = new List<string>();
        if (sections.HasFlag(RmkPickerSection.KeyWithModifiers)) kinds.Add("Key with modifiers");
        if (sections.HasFlag(RmkPickerSection.TapHold)) kinds.Add("Tap and hold");
        if (sections.HasFlag(RmkPickerSection.OneShotKey)) kinds.Add("One-shot key");
        if (sections.HasFlag(RmkPickerSection.LayerWithModifiers)) kinds.Add("Layer with modifiers");
        if (sections.HasFlag(RmkPickerSection.MorseReference)) kinds.Add("Tap dance slot");
        if (sections != RmkPickerSection.None) kinds.Add(RawKind);
        return kinds;
    }
}
