using System.Reflection;
using Microsoft.Win32;
using Perch.Core.Tray;
using Perch.Platform;
using WF = System.Windows.Forms;
using GDI = System.Drawing;

namespace Perch.Windows.Tray;

/// <summary>
/// The Windows end of the tray picture: reads the bird art, asks Windows whether the taskbar is light and how big a small icon is, and turns what
/// <see cref="TrayIconComposer"/> drew into an icon. The drawing itself is in Perch.Core (so it can be tested and looked at on any machine);
/// only the registry, the system metrics and the icon handle are here.
/// </summary>
internal static class TrayIconFactory
{
    private static TrayArtSet? art;

    /// <summary>The bird and zip bag pictures (embedded in the program), read once.</summary>
    private static TrayArtSet Art => art ??= new TrayArtSet(Decode("tray-bird.png"), Decode("tray-bird-on-mouse.png"), Decode("tray-bird-colour.png"),
        Decode("tray-bag.png"), Decode("tray-bag-beans.png"), Decode("tray-bag-colour.png"), Decode("tray-bag-beans-colour.png"));

    private static Pixmap? Decode(string file)
    {
        try
        {
            using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("TrayArt." + file);
            if (stream == null) { Log.Warn("Tray art is missing from the program: " + file); return null; }
            using var bitmap = new GDI.Bitmap(stream);
            var rect = new GDI.Rectangle(0, 0, bitmap.Width, bitmap.Height);
            var data = bitmap.LockBits(rect, GDI.Imaging.ImageLockMode.ReadOnly, GDI.Imaging.PixelFormat.Format32bppArgb);
            try
            {
                var bytes = new byte[Math.Abs(data.Stride) * data.Height];
                System.Runtime.InteropServices.Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
                return Pixmap.FromStraightBgra(bytes, bitmap.Width, bitmap.Height, data.Stride);
            }
            finally { bitmap.UnlockBits(data); }
        }
        catch (Exception e) { Log.Warn("Could not read the tray art " + file + ": " + e.Message); return null; }
    }

    /// <summary>True when the taskbar (and so the tray) is light. The taskbar follows the system theme, not the apps' one.</summary>
    public static bool TaskbarIsLight()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return TrayInk.TaskbarIsLight(key?.GetValue("SystemUsesLightTheme") as int?);
        }
        catch { return false; }
    }

    /// <summary>The pixel size of a small icon at the current scaling (16 at 100%, 20 at 125%, 24 at 150%, 32 at 200%).</summary>
    public static int SmallIconSize() => TrayIconSizes.For(WF.SystemInformation.SmallIconSize.Width);

    /// <summary>
    /// The tray icon: the picture, with Keep Awake's mark when it is on, drawn natively at the current small icon size and at 16, 20, 24 and 32, in one
    /// icon so Windows can pick the exact size it wants. The caller owns the icon and disposes it when it is replaced.
    /// </summary>
    public static GDI.Icon Make(TrayPicture picture, TrayAwakeStyle awake, bool lightTaskbar, int size)
    {
        var ink = TrayInk.For(lightTaskbar);
        var images = TrayIconSizes.Set(size).Select(s => TrayIconComposer.Compose(picture, awake, s, ink, Art)).ToList();
        using var stream = new MemoryStream(IcoWriter.Write(images));
        return new GDI.Icon(stream, new GDI.Size(size, size));
    }

    /// <summary>A picture as the settings page shows it: drawn at <paramref name="size"/> pixels for a light or dark background.</summary>
    public static Pixmap Preview(TrayPicture picture, TrayAwakeStyle awake, bool lightBackground, int size) =>
        TrayIconComposer.Compose(picture, awake, size, TrayInk.For(lightBackground), Art);
}
