using System.Globalization;

namespace Perch.Sync.Core;

// Pieces of the Health page that are plain logic: sharing one battery file writer between features, reading the keys a keyboard last
// reported (for the key use heat map and the never-pressed list), and the Mac's rules for when those are worth showing.

/// <summary>
/// One <see cref="BatteryStore"/> per folder, so every feature that learns a battery level writes through the same object (and the same lock),
/// and a page can hear that a new reading arrived. The Mac's HealthService.logBattery does this for Logitech mice and Bluetooth devices.
/// </summary>
public static class BatteryStores
{
    private static readonly Dictionary<string, BatteryStore> stores = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Raised (on the thread that recorded) with the device kind when a reading was kept. Handlers must not throw and should hop to the UI thread.</summary>
    public static event Action<string>? Recorded;

    /// <summary>Tell listeners to look at a device's last reading again, such as when notices have just been switched on.</summary>
    public static void Announce(string deviceKind)
    {
        try { Recorded?.Invoke(deviceKind); } catch (Exception) { }
    }

    public static BatteryStore For(string directory)
    {
        var key = Path.GetFullPath(directory);
        lock (stores)
        {
            if (!stores.TryGetValue(key, out var store)) stores[key] = store = new BatteryStore(directory);
            return store;
        }
    }

    /// <summary>
    /// Note a battery reading for a device (by its kind, as in the config). Kept only when it adds something: the level or charging state
    /// changed, or at least half an hour has passed (<see cref="BatteryTrend.ShouldKeep"/>). Returns whether it was kept. Never throws.
    /// </summary>
    public static bool Record(string directory, string deviceKind, int percent, bool charging, DateTimeOffset? at = null)
    {
        if (string.IsNullOrEmpty(deviceKind) || percent is < 0 or > 100) return false;
        try
        {
            var sample = new BatterySample(at ?? DateTimeOffset.Now, percent, charging);
            var store = For(directory);
            var key = Path.GetFullPath(directory) + "|" + deviceKind;
            lock (stores)
            {
                // A device reports every couple of minutes; remember the last reading kept so an unchanged one costs no file read.
                if (!lastKept.TryGetValue(key, out var last)) lastKept[key] = last = store.Samples(deviceKind).LastOrDefault();
                if (!BatteryTrend.ShouldKeep(sample, last)) return false;
            }
            var kept = store.Record(sample, deviceKind);
            if (kept)
            {
                lock (stores) lastKept[key] = sample;
                try { Recorded?.Invoke(deviceKind); } catch (Exception) { }
            }
            return kept;
        }
        catch (Exception) { return false; }
    }

    private static readonly Dictionary<string, BatterySample?> lastKept = new(StringComparer.OrdinalIgnoreCase);
}

/// <summary>The keys a keyboard last reported, as Perch.Keyboards keeps them: a header line (<c>layers rows cols options ticks</c>), then the keymap as base64.</summary>
public sealed record LastKeysData(int Layers, int Rows, int Cols, IReadOnlyList<int> Options, DateTime SavedUtc, IReadOnlyList<int> Codes)
{
    /// <summary>The codes of one layer, row by row (<c>row * cols + col</c>), or empty if the layer does not exist.</summary>
    public IReadOnlyList<int> Layer(int layer)
    {
        var per = Rows * Cols;
        if (per <= 0 || layer < 0 || (layer + 1) * per > Codes.Count) return Array.Empty<int>();
        return Codes.Skip(layer * per).Take(per).ToList();
    }
}

public static class LastKeysFile
{
    /// <summary>Where the file for a keyboard is: <c>keyboard-state\4f57-4110.last-keys</c> under Perch's data folder.</summary>
    public static string PathFor(string dataDir, int vendorId, int productId) =>
        Path.Combine(dataDir, "keyboard-state", $"{vendorId:x4}-{productId:x4}.last-keys");

    /// <summary>Parse the file's text. Null for anything that is not a well formed keymap (a short file, a bad number): never throws.</summary>
    public static LastKeysData? Parse(string text)
    {
        try
        {
            var lines = text.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.TrimEnd('\r')).ToArray();
            if (lines.Length < 2) return null;
            var head = lines[0].Split(' ');
            if (head.Length < 5) return null;
            var layers = int.Parse(head[0], CultureInfo.InvariantCulture);
            var rows = int.Parse(head[1], CultureInfo.InvariantCulture);
            var cols = int.Parse(head[2], CultureInfo.InvariantCulture);
            if (layers <= 0 || rows <= 0 || cols <= 0 || layers > 32 || rows > 64 || cols > 64) return null;
            var options = head[3].Split(',', StringSplitOptions.RemoveEmptyEntries).Select(t => int.TryParse(t, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v) && v is >= 0 and < 64 ? v : 0).Take(16).ToList();
            var ticks = long.Parse(head[4], CultureInfo.InvariantCulture);
            var bytes = Convert.FromBase64String(lines[1].Trim());
            var count = layers * rows * cols;
            if (bytes.Length < count * 2) return null;
            var codes = new int[count];
            for (var i = 0; i < count; i++) codes[i] = bytes[i * 2] << 8 | bytes[i * 2 + 1];      // big-endian, as the keyboard stores them
            return new LastKeysData(layers, rows, cols, options, new DateTime(ticks, DateTimeKind.Utc), codes);
        }
        catch (Exception e) when (e is FormatException or OverflowException or ArgumentException) { return null; }
    }

    public static LastKeysData? Load(string dataDir, int vendorId, int productId)
    {
        try
        {
            var path = PathFor(dataDir, vendorId, productId);
            return File.Exists(path) ? Parse(File.ReadAllText(path)) : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }
}

/// <summary>When the key use extras are worth showing, and how a key's heat is coloured (the Mac's HealthPage rules).</summary>
public static class KeyHeatReport
{
    /// <summary>The Mac lists never-pressed keys only after at least 3 days of counting and 300 presses, so a quiet week does not make every key look unused.</summary>
    public static bool ShowNeverPressed(int daysCounted, int totalPresses) => daysCounted >= 3 && totalPresses >= 300;

    /// <summary>How many never-pressed keys are listed (the Mac lists 14).</summary>
    public const int NeverPressedLimit = 14;

    /// <summary>
    /// The colour of a key with this heat (0 to 1): the cap's own colour when cold, an orange that deepens as it gets busier. Returns
    /// alpha 0 for a key with no heat, meaning "use the usual cap colour". ARGB bytes.
    /// </summary>
    public static (byte A, byte R, byte G, byte B) Colour(double heat)
    {
        if (double.IsNaN(heat) || heat <= 0) return (0, 0, 0, 0);
        var h = Math.Clamp(heat, 0, 1);
        // Pale amber at the low end through to a strong orange, with more opacity as it gets busier.
        byte Lerp(byte from, byte to) => (byte)Math.Round(from + (to - from) * h);
        return ((byte)Math.Round(70 + 185 * h), 255, Lerp(190, 120), Lerp(90, 0));
    }
}
