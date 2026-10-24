namespace Perch.Keyboards.Core;

public enum RmkUniversalKind { Control, Symbol, RussianLetter }

/// <summary>One of the firmware's Universal Symbols actions: a <c>User(id)</c> action that types the same character whichever layout the computer is in.</summary>
public sealed record RmkUniversal(byte Id, RmkUniversalKind Kind, string Glyph, string Name, string Detail = "");

/// <summary>
/// The Ergohaven firmware's Universal Symbols, Russian letters and layout controls, which ride on RMK's <c>User(id)</c> action. The numbers (0x80 to 0x84 for the
/// layout controls, 0x90 to 0xAF for 32 punctuation marks, 0xB0 to 0xB3 for four Russian letters) are wire facts taken from Entropy's published table; the names are Perch's.
/// A symbol needs capability bit 0x02, a Russian letter 0x04.
/// </summary>
public static class RmkUniversalSymbols
{
    public const byte ControlStart = 0x80, SymbolStart = 0x90, RussianStart = 0xB0;

    public static readonly IReadOnlyList<RmkUniversal> Controls = new RmkUniversal[]
    {
        new(0x80, RmkUniversalKind.Control, "Toggle", "Toggle English and Russian", "Switches the keyboard's idea of the input layout between English and Russian, and tells the computer to switch too."),
        new(0x81, RmkUniversalKind.Control, "Sync", "Sync the layout state", "Makes the keyboard's idea of the layout match the computer's, without changing the computer's."),
        new(0x82, RmkUniversalKind.Control, "EN", "Switch to English", "Switches to the English input layout."),
        new(0x83, RmkUniversalKind.Control, "RU", "Switch to Russian", "Switches to the Russian input layout."),
        new(0x84, RmkUniversalKind.Control, "macOS", "Toggle PC and macOS Russian mappings", "Switches between the Russian layout positions a PC uses and those macOS uses."),
    };

    private static readonly (string Glyph, string Name)[] SymbolTable =
    {
        (".", "Full stop"), (",", "Comma"), (";", "Semicolon"), (":", "Colon"), ("!", "Exclamation mark"), ("?", "Question mark"), ("/", "Slash"), ("`", "Grave accent"),
        ("~", "Tilde"), ("'", "Apostrophe"), ("\"", "Quotation mark"), ("(", "Left parenthesis"), (")", "Right parenthesis"), ("[", "Left bracket"), ("]", "Right bracket"),
        ("{", "Left brace"), ("}", "Right brace"), ("<", "Less-than sign"), (">", "Greater-than sign"), ("-", "Hyphen-minus"), ("+", "Plus sign"), ("*", "Asterisk"),
        ("=", "Equals sign"), ("#", "Number sign"), ("@", "At sign"), ("$", "Dollar sign"), ("%", "Percent sign"), ("^", "Caret"), ("&", "Ampersand"), ("|", "Vertical bar"),
        ("\\", "Backslash"), ("_", "Underscore"),
    };

    private static readonly (string Glyph, string Name)[] RussianTable =
    {
        ("х", "Russian letter х"), ("б", "Russian letter б"), ("ю", "Russian letter ю"), ("ъ", "Russian letter ъ"),
    };

    public static readonly IReadOnlyList<RmkUniversal> Symbols = SymbolTable.Select((s, i) => new RmkUniversal((byte)(SymbolStart + i), RmkUniversalKind.Symbol, s.Glyph, s.Name)).ToList();

    public static readonly IReadOnlyList<RmkUniversal> RussianLetters = RussianTable.Select((s, i) => new RmkUniversal((byte)(RussianStart + i), RmkUniversalKind.RussianLetter, s.Glyph, s.Name)).ToList();

    private static readonly Dictionary<byte, RmkUniversal> ById = Controls.Concat(Symbols).Concat(RussianLetters).ToDictionary(u => u.Id);

    /// <summary>The Universal action for a <c>User</c> id, or null for any other user action.</summary>
    public static RmkUniversal? Find(byte id) => ById.GetValueOrDefault(id);

    /// <summary>The action a Universal entry sets on a key: <c>Single(User(id))</c>.</summary>
    public static RmkKeyAction ActionFor(RmkUniversal u) => RmkKeyAction.Single(RmkAction.User(u.Id));
}
