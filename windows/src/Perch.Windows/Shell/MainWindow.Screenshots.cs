using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Windows.Shell;

/// <summary>
/// <c>--screenshots &lt;folder&gt;</c>: saves a picture of each page for the documentation. It only runs against a throwaway data folder
/// (PERCH_REGISTRY_DIR) with a made-up mouse list, so nobody's own setup ends up in the docs.
/// </summary>
internal sealed partial class MainWindow
{
    public async Task SaveScreenshotsAsync(string folder)
    {
        Directory.CreateDirectory(folder);
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = -32000; Top = 0;
        Width = 1280; Height = 800;
        ShowInTaskbar = false;
        ShowActivated = false;
        Show();
        await Task.Delay(1500);

        foreach (var id in pages.Keys.ToList()) await Shoot(folder, id, id);

        var devices = features.Devices().ToList();
        // Mice that are not plugged in here still have a Buttons page, which needs nothing from the hardware.
        devices.Add(new DeviceInfo { Kind = DeviceKinds.MxMaster3S, Title = "MX Master 3S", Class = DeviceClass.Mouse, Status = "Connected", Tone = StatusTone.Good });
        foreach (var d in devices)
        {
            SelectDevice(d);
            foreach (var id in devicePageIds.ToList()) await Shoot(folder, id, $"{d.Kind}.{id}");
        }
    }

    private async Task Shoot(string folder, string id, string name)
    {
        try
        {
            back.Clear();                  // so the back button reads as it would arriving from the hub
            Go(id, animate: false);
            await Task.Delay(1200);
            if (Content is FrameworkElement root) Save(root, Path.Combine(folder, name + ".png"));
        }
        catch (Exception e) { Log.Error("Screenshot failed: " + name, e); }
    }

    internal static void Save(FrameworkElement element, string file)
    {
        const double scale = 1.5;
        element.UpdateLayout();
        var bitmap = new RenderTargetBitmap((int)(element.ActualWidth * scale), (int)(element.ActualHeight * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        bitmap.Render(element);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream = File.Create(file);
        png.Save(stream);
    }
}
