using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Perch.Platform;

namespace Perch.Pointer.ZoomTools;

// Copy to the clipboard and save as a PNG: the picture exactly as it is on the screen now (the zoomed view with the drawing), at the display's own pixels.

internal sealed partial class ZoomOverlayWindow
{
    private BitmapSource RenderResult()
    {
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen()) Paint(dc, 1.0, export: true);
        var target = new RenderTargetBitmap(PixelWidth, PixelHeight, 96, 96, PixelFormats.Pbgra32);
        target.Render(visual);
        target.Freeze();
        return target;
    }

    private void CopyToClipboard()
    {
        try
        {
            var image = RenderResult();
            for (var attempt = 0; ; attempt++)
            {
                try { Clipboard.SetImage(image); break; }
                catch (System.Runtime.InteropServices.COMException) when (attempt < 4) { Thread.Sleep(60); }     // another program has the clipboard for a moment
            }
            Say("Copied to the clipboard");
        }
        catch (Exception e)
        {
            Log.Warn("Could not copy the picture: " + e.Message);
            Say("Could not copy the picture");
        }
    }

    private void SaveToFile()
    {
        try
        {
            var image = RenderResult();
            var pictures = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
            var dialog = new Microsoft.Win32.SaveFileDialog
            {
                Title = "Save the picture",
                Filter = "PNG image (*.png)|*.png",
                DefaultExt = ".png",
                AddExtension = true,
                OverwritePrompt = true,
                FileName = "Perch " + DateTime.Now.ToString("yyyy-MM-dd HH-mm-ss"),
            };
            if (Directory.Exists(pictures)) dialog.InitialDirectory = pictures;
            Suspended = true;                     // the dialog takes the focus; that is not a reason to leave
            bool? chosen;
            try { chosen = dialog.ShowDialog(this); }
            finally { Suspended = false; }
            Activate();
            Focus();
            if (chosen != true) return;
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            using (var stream = File.Create(dialog.FileName)) encoder.Save(stream);
            Say("Saved " + Path.GetFileName(dialog.FileName), 2.4);
        }
        catch (Exception e)
        {
            Suspended = false;
            Log.Warn("Could not save the picture: " + e.Message);
            Say("Could not save the picture");
        }
    }
}
