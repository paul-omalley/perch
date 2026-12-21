using System.Windows.Media.Imaging;

namespace Perch.Windows.Shell;

/// <summary>The device photos (vendor artwork, personal use only, as on the Mac), by device kind.</summary>
internal static class DeviceArt
{
    private static readonly Dictionary<string, string> files = new()
    {
        ["istPro"] = "IST-Pro.png",
        ["huge"] = "HUGE.png",
        ["mxMaster3S"] = "MX-Master-3S.png",
        ["mxMaster4"] = "MX-Master-4.png",
        ["spotlight1"] = "Spotlight-1.png",
        ["spotlight2"] = "Spotlight-2.png",
        ["proX2Superstrike"] = "G-PRO-X2-Superstrike.png",
    };

    private static readonly Dictionary<string, BitmapImage?> cache = new();

    private static readonly Dictionary<string, BitmapImage?> fullCache = new();

    /// <summary>The photo at working size (up to 900 px wide), for the Buttons diagram.</summary>
    public static BitmapImage? Full(string? kind)
    {
        if (kind == null || !files.TryGetValue(kind, out var file)) return null;
        if (fullCache.TryGetValue(kind, out var hit)) return hit;
        BitmapImage? img = null;
        try
        {
            img = new BitmapImage();
            img.BeginInit();
            img.UriSource = new Uri($"pack://application:,,,/Perch;component/Assets/VendorArt/{file}", UriKind.Absolute);
            img.DecodePixelWidth = 900;
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.EndInit();
            img.Freeze();
        }
        catch (Exception e) { Log.Warn($"Could not load the full photo for {kind}: {e.Message}"); img = null; }
        fullCache[kind] = img;
        return img;
    }

    public static BitmapImage? For(string? kind)
    {
        if (kind == null || !files.TryGetValue(kind, out var file)) return null;
        if (cache.TryGetValue(kind, out var hit)) return hit;
        BitmapImage? img = null;
        try
        {
            img = new BitmapImage();
            img.BeginInit();
            img.UriSource = new Uri($"pack://application:,,,/Perch;component/Assets/VendorArt/{file}", UriKind.Absolute);
            img.DecodePixelWidth = 400;
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.EndInit();
            img.Freeze();
        }
        catch (Exception e) { Log.Warn($"Could not load the photo for {kind}: {e.Message}"); img = null; }
        cache[kind] = img;
        return img;
    }
}
