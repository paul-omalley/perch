using System.Windows.Media;

namespace Perch.Platform.Ui;

/// <summary>Loads bundled OFL fonts (Roboto Flex by default) from the Fonts folder beside Perch.exe, with Segoe UI Variable fallback.</summary>
public static class MaterialFonts
{
    public static readonly IReadOnlyList<(string Id, string Title, string Description, string FamilyName)> Choices = new[]
    {
        ("system", "Default (Roboto Flex)", "The Material 3 Expressive typeface.", "Roboto Flex"),
        ("robotoFlex", "Roboto Flex (Material)", "Variable humanist sans used by Material 3.", "Roboto Flex"),
        ("sanFrancisco", "System (Segoe UI)", "Windows' own interface font.", "Segoe UI Variable"),
        ("inter", "Inter", "Clean screen-first sans serif.", "Inter"),
        ("geist", "Geist", "Crisp technical sans serif.", "Geist"),
        ("manrope", "Manrope", "Modern geometric sans serif.", "Manrope"),
        ("dmSans", "DM Sans", "Friendly low-contrast geometric sans.", "DM Sans"),
        ("jakarta", "Plus Jakarta Sans", "Warm rounded display and UI sans.", "Plus Jakarta Sans"),
    };

    private static readonly Dictionary<string, FontFamily> Cache = new(StringComparer.OrdinalIgnoreCase);

    public static FontFamily Resolve(string? id)
    {
        var key = string.IsNullOrWhiteSpace(id) ? "system" : id.Trim();
        if (Cache.TryGetValue(key, out var cached)) return cached;
        var choice = Choices.FirstOrDefault(c => string.Equals(c.Id, key, StringComparison.OrdinalIgnoreCase));
        var familyName = choice.FamilyName ?? "Roboto Flex";
        FontFamily family;
        if (familyName == "Segoe UI Variable")
        {
            family = new FontFamily("Segoe UI Variable, Segoe UI");
        }
        else
        {
            family = LoadBundled(familyName) ?? new FontFamily("Segoe UI Variable, Segoe UI");
        }
        Cache[key] = family;
        return family;
    }

    private static FontFamily? LoadBundled(string familyName)
    {
        try
        {
            var dir = Path.Combine(AppContext.BaseDirectory, "Fonts");
            if (!Directory.Exists(dir)) return null;
            var uri = new Uri(dir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar, UriKind.Absolute);
            var found = Fonts.GetFontFamilies(uri).FirstOrDefault(f =>
                f.FamilyNames.Values.Any(n => string.Equals(n, familyName, StringComparison.OrdinalIgnoreCase) ||
                                              n.StartsWith(familyName, StringComparison.OrdinalIgnoreCase)));
            return found;
        }
        catch (Exception e)
        {
            Log.Warn("MaterialFonts: could not load " + familyName + ": " + e.Message);
            return null;
        }
    }
}
