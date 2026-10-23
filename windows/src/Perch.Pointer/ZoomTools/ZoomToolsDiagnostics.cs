using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// <c>Perch.exe --zoom-check &lt;prefix&gt;</c>: the pure self check (<see cref="ZoomToolsCheck"/>) plus a read-only look at this PC's displays and whether a screen copy
/// works on each (the copy is dropped at once). It shows no overlay, registers no hot key and writes no picture.
/// </summary>
public static class ZoomToolsDiagnostics
{
    public static int Run(string prefix, out string reportPath, string version)
    {
        List<DisplayFact>? displays = null;
        var snapshots = new List<SnapshotFact>();
        try
        {
            var monitors = OverlayWindow.Monitors();
            displays = monitors.Select((m, i) => new DisplayFact(i, m.X, m.Y, m.Width, m.Height, m.Scale, m.Primary)).ToList();
            for (var i = 0; i < monitors.Count; i++)
            {
                try
                {
                    using var grabber = new ScreenGrabber();
                    var ok = grabber.Grab(monitors[i].X, monitors[i].Y, monitors[i].Width, monitors[i].Height);
                    snapshots.Add(new SnapshotFact(i, ok, grabber.Width, grabber.Height, ok ? null : "Windows would not copy this display"));
                }
                catch (Exception e) { snapshots.Add(new SnapshotFact(i, false, 0, 0, e.Message)); }
            }
        }
        catch (Exception e) { Log.Warn("Zoom check could not read the displays: " + e.Message); }
        return ZoomToolsCheck.Run(prefix, out reportPath, displays, snapshots, version);
    }
}
