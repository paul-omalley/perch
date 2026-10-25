using System.IO;
using System.Windows.Media.Imaging;
using Perch.Keyboards.Core;
using Perch.Platform;

namespace Perch.Keyboards;

/// <summary>
/// The picture on a keyboard's card on Home: a photo of the real board the person chose, or Perch's drawing of its keys. The photo is kept as a PNG under
/// <c>%APPDATA%\Perch\keyboard-photos</c>, one per keyboard, never sent anywhere (a photo stays on the machine it was chosen on, as on the Mac). The Mac also cuts the board out of its
/// background; Windows has nothing to do that with, so the photo is used as it is, best taken from above on a plain background.
/// </summary>
internal static class KeyboardPhotos
{
    /// <summary>The longest side a kept photo has: a card shows it at a few hundred pixels.</summary>
    public const int MaxSide = 900;
    public const long MaxFileBytes = 20_000_000;

    /// <summary>Raised on whatever thread changed it, after a photo was kept or removed (Home redraws the card).</summary>
    public static event Action? Changed;

    public static string Folder(string dataDir) => Path.Combine(dataDir, "keyboard-photos");

    public static string PathFor(string dataDir, int vendorId, int productId) => Path.Combine(Folder(dataDir), ViaDefinitionImport.Kind(vendorId, productId) + ".png");

    public static bool Has(string dataDir, int vendorId, int productId) => File.Exists(PathFor(dataDir, vendorId, productId));

    /// <summary>The kept photo, ready to draw (read once and frozen), or null if there is none or it cannot be read.</summary>
    public static BitmapSource? Load(string dataDir, int vendorId, int productId)
    {
        try
        {
            var path = PathFor(dataDir, vendorId, productId);
            if (!File.Exists(path)) return null;
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.UriSource = new Uri(path);
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (Exception e) { Log.Warn("Could not read the keyboard's photo: " + e.Message); return null; }
    }

    /// <summary>Keep <paramref name="source"/> (any picture Windows can read) as this keyboard's photo, scaled down to <see cref="MaxSide"/>. Returns a sentence if it did not work, or null.</summary>
    public static string? Choose(string dataDir, int vendorId, int productId, string source)
    {
        try
        {
            var info = new FileInfo(source);
            if (!info.Exists || info.Length > MaxFileBytes) return "That picture is missing or too big (the limit is 20 MB).";
            BitmapFrame frame;
            using (var stream = File.OpenRead(source))
                frame = BitmapFrame.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            BitmapSource shown = frame;
            var longest = Math.Max(frame.PixelWidth, frame.PixelHeight);
            if (longest > MaxSide)
            {
                var scale = (double)MaxSide / longest;
                shown = new TransformedBitmap(frame, new System.Windows.Media.ScaleTransform(scale, scale));
            }
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(shown));
            Directory.CreateDirectory(Folder(dataDir));
            var path = PathFor(dataDir, vendorId, productId);
            var temp = path + ".tmp";
            using (var output = File.Create(temp)) encoder.Save(output);
            File.Move(temp, path, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException or InvalidOperationException or ArgumentException or FileFormatException)
        {
            Log.Warn("Could not keep the keyboard's photo: " + e.Message);
            return "Perch could not read that picture: " + e.Message;
        }
        Changed?.Invoke();
        return null;
    }

    /// <summary>Go back to Perch's drawing of the keys.</summary>
    public static void Remove(string dataDir, int vendorId, int productId)
    {
        try { File.Delete(PathFor(dataDir, vendorId, productId)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("Could not remove the keyboard's photo: " + e.Message); return; }
        Changed?.Invoke();
    }
}
