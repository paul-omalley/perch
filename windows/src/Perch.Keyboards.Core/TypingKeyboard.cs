namespace Perch.Keyboards.Core;

/// <summary>
/// The on-screen keyboard of the typing test: a plain QWERTY on which the next key is lit, and after a test the keys that were missed are shaded. Pure: the page only
/// draws what this says (the Mac's <c>TypingKeyboard</c>).
/// </summary>
public static class TypingKeyboardLayout
{
    /// <summary>The four letter rows, as the keys under the fingers (no Shift).</summary>
    public static readonly IReadOnlyList<string> Rows = new[] { "`1234567890-=", "qwertyuiop[]\\", "asdfghjkl;'", "zxcvbnm,./" };

    /// <summary>How far each row is indented, in key-widths of the Mac's drawing (22 and 34 and 56 points of a 34 point key).</summary>
    public static readonly IReadOnlyList<double> Indents = new[] { 0.0, 22.0, 34.0, 56.0 };

    private static readonly Dictionary<char, char> Shifted = new()
    {
        ['~'] = '`', ['!'] = '1', ['@'] = '2', ['#'] = '3', ['$'] = '4', ['%'] = '5', ['^'] = '6', ['&'] = '7', ['*'] = '8', ['('] = '9', [')'] = '0', ['_'] = '-', ['+'] = '=',
        ['{'] = '[', ['}'] = ']', ['|'] = '\\', [':'] = ';', ['"'] = '\'', ['<'] = ',', ['>'] = '.', ['?'] = '/',
    };

    /// <summary>The key under a character, and whether it needs Shift.</summary>
    public static (char Key, bool Shift) KeyFor(char c)
    {
        if (Shifted.TryGetValue(c, out var basic)) return (basic, true);
        if (char.IsUpper(c)) return (char.ToLowerInvariant(c), true);
        return (c, false);
    }

    /// <summary>What a key is called on its cap: the letter in capitals, the symbol as it is.</summary>
    public static string Cap(char key) => key == ' ' ? "space" : char.ToUpperInvariant(key).ToString();

    /// <summary>How strongly a key is shaded after a test, 0 (not at all) to 1: its misses against the worst key's. Zero for a key that was not missed.</summary>
    public static double Shade(IReadOnlyDictionary<char, int> errors, char key)
    {
        if (!errors.TryGetValue(key, out var e) || e <= 0) return 0;
        var max = Math.Max(1, errors.Values.DefaultIfEmpty(1).Max());
        return 0.25 + 0.55 * e / max;
    }
}
