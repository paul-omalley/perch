using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Perch.Devices.Core;
using Perch.Platform;
using Perch.Platform.Ui;

namespace Perch.Devices;

/// <summary>The device photos stored with this feature: the IST Pro and HUGE photos, and ELECOM's catalogue pictures.</summary>
internal static class DeviceImages
{
    private static readonly Dictionary<string, ImageSource?> cache = new();

    /// <summary>The vendor photo for a built-in device kind ("istPro", "huge"), or null.</summary>
    public static ImageSource? VendorArt(string kind) => kind switch
    {
        "istPro" => Load("Assets/VendorArt/IST-Pro.png", null),
        "huge" => Load("Assets/VendorArt/HUGE.png", null),
        _ => null,
    };

    /// <summary>An ELECOM catalogue picture by file name, cropped to the part Mouse Assistant shows.</summary>
    public static ImageSource? Catalogue(string? file, double[]? crop) =>
        string.IsNullOrEmpty(file) || file.Contains('/') || file.Contains('\\') ? null : Load("Assets/ElecomCatalog/" + file, crop);

    private static ImageSource? Load(string resource, double[]? crop)
    {
        var key = resource + (crop == null ? "" : string.Join(",", crop));
        if (cache.TryGetValue(key, out var hit)) return hit;
        ImageSource? result = null;
        try
        {
            var img = new BitmapImage();
            img.BeginInit();
            img.UriSource = new Uri($"pack://application:,,,/Perch.Devices;component/{resource}", UriKind.Absolute);
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.EndInit();
            img.Freeze();
            result = img;
            if (crop != null)
            {
                var (x, y, w, h) = ElecomCatalog.CropPixels(crop, img.PixelWidth, img.PixelHeight);
                var cropped = new CroppedBitmap(img, new Int32Rect(x, y, w, h));
                cropped.Freeze();
                result = cropped;
            }
        }
        catch (Exception e) { Log.Warn($"Could not load the picture {resource}: {e.Message}"); result = null; }
        cache[key] = result;
        return result;
    }

    /// <summary>A card with the photo in it, as the header of a device page (rounded by the card). Null if there is no photo.</summary>
    public static FrameworkElement? HeaderPhoto(ImageSource? source)
    {
        if (source == null) return null;
        var image = new System.Windows.Controls.Image { Source = source, Height = 150, Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Center };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        var card = Ui.Card(image, 12);
        card.Margin = new Thickness(0, 0, 0, 18);
        return card;
    }
}
