using System.Globalization;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace Perch.Keyboards.Core;

/// <summary>A firmware release as a keyboard reports it: a version and, for Keychron, the date it was built (the Mac's <c>FirmwareBuild</c>).</summary>
public sealed record FirmwareBuild(string Text, string? Version = null, DateTime? Date = null)
{
    private static readonly Regex KeychronDate = new(@"(\d{4})-(\d{2})-(\d{2})(?:-(\d{2}):(\d{2}):(\d{2}))?", RegexOptions.CultureInvariant);
    private static readonly Regex BuildStamp = new(@"(\d{4})-(\d{2})-(\d{2})-(\d{2}):(\d{2}):(\d{2})", RegexOptions.CultureInvariant);

    /// <summary>Keychron reports "v1.0.5 2024-11-09-03:43:17" (version, then QMK's build date and time).</summary>
    public static FirmwareBuild ParseKeychron(string text)
    {
        var trimmed = (text ?? "").Trim();
        var first = trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
        var version = first != null && first.StartsWith('v') ? first[1..] : null;
        DateTime? date = null;
        if (KeychronDate.Match(trimmed) is { Success: true } m)
        {
            int N(int i) => m.Groups[i].Success ? int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture) : 0;
            date = Make(N(1), N(2), N(3), N(4), N(5), N(6));
        }
        return new FirmwareBuild(trimmed, version, date);
    }

    private static DateTime? Make(int y, int mo, int d, int h, int mi, int s)
    {
        try { return new DateTime(y, mo, d, h, mi, s, DateTimeKind.Utc); }
        catch (ArgumentOutOfRangeException) { return null; }
    }

    /// <summary>
    /// QMK builds embed their build date and time ("2024-11-09-10:47:01") in the firmware, in the same form the keyboard reports it. The latest plausible one in a file is when that
    /// file was built.
    /// </summary>
    public static DateTime? EmbeddedDate(byte[] image)
    {
        var text = System.Text.Encoding.UTF8.GetString(image);
        DateTime? best = null;
        foreach (Match m in BuildStamp.Matches(text))
        {
            int N(int i) => int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture);
            if (N(1) is < 2015 or > 2045 || N(2) is < 1 or > 12 || N(3) is < 1 or > 31 || N(4) >= 24 || N(5) >= 60 || N(6) >= 60) continue;
            if (Make(N(1), N(2), N(3), N(4), N(5), N(6)) is { } d && (best == null || d > best)) best = d;
        }
        return best;
    }

    public static string Sha256Hex(byte[] image) => Convert.ToHexString(SHA256.HashData(image)).ToLowerInvariant();
}

/// <summary>How a firmware file compares with what is on the keyboard.</summary>
public enum FirmwareAge { Newer, Same, Older, Uncertain, Unknown }

public static class FirmwareAges
{
    /// <summary>An exact comparison, from the build date inside the file against the keyboard's own: a minute either way is the same build.</summary>
    public static FirmwareAge Exact(DateTime? fileBuilt, FirmwareBuild installed)
    {
        if (fileBuilt is not { } built || installed.Date is not { } have) return FirmwareAge.Unknown;
        var gap = (built - have).TotalSeconds;
        return gap > 60 ? FirmwareAge.Newer : gap < -60 ? FirmwareAge.Older : FirmwareAge.Same;
    }

    public static string Describe(FirmwareAge age) => age switch
    {
        FirmwareAge.Newer => "Built after the firmware on the keyboard.",
        FirmwareAge.Same => "The same build as the firmware on the keyboard.",
        FirmwareAge.Older => "Built before the firmware on the keyboard, so it would be a downgrade.",
        FirmwareAge.Uncertain => "Close to the keyboard's own build date, so it cannot be told apart from an older one.",
        _ => "The file or the keyboard carries no build date, so Perch cannot say whether it is newer.",
    };

    /// <summary>Whether the version Perch read is at least major.minor.patch (for QwertyKeys' own updater's rule).</summary>
    public static bool AtLeast(string? version, int major, int minor, int patch)
    {
        var parts = (version ?? "").Split('.').Select(p => int.TryParse(p, out var n) ? n : -1).ToArray();
        if (parts.Length != 3 || parts.Any(p => p < 0)) return false;
        return (parts[0], parts[1], parts[2]).CompareTo((major, minor, patch)) >= 0;
    }
}

/// <summary>What the Firmware page says, worked out from what a keyboard reported. Pure, so it can be tested without a keyboard or a window.</summary>
public static class FirmwareText
{
    public const string AliceGuideUrl = "https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0";
    public const string KeychronPagesUrl = "https://www.keychron.com/pages/firmware-and-json-files-of-the-keychron-qmk-v-and-v-max-series-keyboards";

    /// <summary>Reasons to doubt a firmware file, apart from its contents: older than what is installed, undatable, or the wrong name (the Mac's <c>doubts</c>).</summary>
    public static List<string> Doubts(string fileName, string boardTitle, FirmwareAge age)
    {
        var list = new List<string>();
        switch (age)
        {
            case FirmwareAge.Older: list.Add("This file is older than the firmware on the keyboard. Flashing it would be a downgrade."); break;
            case FirmwareAge.Uncertain: list.Add("This file was published within a day of the firmware on the keyboard and carries no exact build date, so Perch cannot tell whether it is older."); break;
            case FirmwareAge.Unknown: list.Add("Perch cannot tell whether this file is newer or older than the firmware on the keyboard."); break;
        }
        var tokens = ViaRepository.TokensForTitle(boardTitle).Where(t => t != "keychron" && t != "max").ToList();
        if (tokens.Count > 0 && !tokens.Any(t => fileName.Contains(t, StringComparison.OrdinalIgnoreCase)))
            list.Add($"The file's name does not mention {boardTitle}. Make sure it is for this exact model.");
        return list;
    }

    /// <summary>The "On the keyboard now" rows: (name, value).</summary>
    public static List<(string Name, string Value)> Installed(FirmwareBuild? keychron, string? chip, Keychron.Bootloader bootloader, IReadOnlyList<string>? aliceChips, string? standard)
    {
        var rows = new List<(string, string)>();
        if (keychron != null)
        {
            rows.Add(("Firmware", keychron.Version is { } v ? "v" + v : keychron.Text));
            if (keychron.Date is { } d) rows.Add(("Built", d.ToString("d MMM yyyy", CultureInfo.InvariantCulture)));
            if (chip != null) rows.Add(("Chip", chip + (bootloader == Keychron.Bootloader.Stm32 ? ", STM32 bootloader" : bootloader == Keychron.Bootloader.Wb32 ? ", WB32 bootloader" : "")));
        }
        if (aliceChips is { Count: > 0 }) rows.Add(("Firmware", QmkFirmwareVersions.Describe(aliceChips)));
        if (keychron == null && aliceChips is not { Count: > 0 }) rows.Add(("Firmware", standard is { } s ? "v" + s : "The keyboard does not report a version"));
        return rows;
    }
}
