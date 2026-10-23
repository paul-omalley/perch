namespace Perch.Pointer.Core;

// Hide Desktop on Windows works by hiding the desktop's icon layer (the SysListView32 inside Explorer's SHELLDLL_DefView), which leaves the wallpaper
// showing and nothing moved. Covering the icons with a window of our own does not work on Windows 10 and 11: the icons live in a window that sits above
// anything a normal app can put just over the wallpaper. The rules below (hide, keep hidden, always put back) are pure so they are tested anywhere; the
// real Windows calls sit behind IDesktopIconShell.

/// <summary>The desktop's icon layer, as the Windows side offers it. Handles are opaque numbers; 0 means "not there".</summary>
public interface IDesktopIconShell
{
    /// <summary>The icon layer of the desktop right now, or 0 when Explorer has none (Explorer is restarting, or this Windows is arranged differently).</summary>
    long FindIconLayer();
    bool IsVisible(long layer);
    /// <summary>Show or hide the layer. Must not block on Explorer (post the request).</summary>
    void SetVisible(long layer, bool visible);
}

/// <summary>A note left on disk while the icons are hidden, so a Perch that was killed or crashed can put them back the next time it starts.</summary>
public interface IDesktopIconMarker
{
    bool Exists { get; }
    void Write();
    void Clear();
}

/// <summary>Hides and shows the desktop icons, and guarantees they come back: the marker is written before anything is hidden and removed only after the icons are shown again.</summary>
public sealed class DesktopIconHider
{
    private readonly IDesktopIconShell shell;
    private readonly IDesktopIconMarker marker;

    public DesktopIconHider(IDesktopIconShell shell, IDesktopIconMarker marker) { this.shell = shell; this.marker = marker; }

    /// <summary>True while Perch is keeping the icons hidden.</summary>
    public bool IsHidden { get; private set; }

    /// <summary>Hide the icons. False when there is no icon layer to hide (nothing is changed and no marker is left).</summary>
    public bool Hide()
    {
        if (IsHidden) return true;
        var layer = shell.FindIconLayer();
        if (layer == 0) return false;
        marker.Write();                         // first, so a crash after this point is always repaired
        shell.SetVisible(layer, false);
        IsHidden = true;
        return true;
    }

    /// <summary>Show the icons again. Safe to call at any time, any number of times.</summary>
    public void Show()
    {
        var layer = shell.FindIconLayer();
        if (layer != 0) shell.SetVisible(layer, true);
        IsHidden = false;
        marker.Clear();
    }

    /// <summary>Called every second or so while hidden: Explorer makes a new, visible icon layer when it restarts and can show the old one again, so hide it again.</summary>
    public bool KeepHidden()
    {
        if (!IsHidden) return false;
        var layer = shell.FindIconLayer();
        if (layer == 0 || !shell.IsVisible(layer)) return false;
        shell.SetVisible(layer, false);
        return true;
    }

    /// <summary>At start: if a previous Perch left the marker (it was killed or crashed with the icons hidden), show them and clear it. True when that happened.</summary>
    public bool RecoverFromLastRun()
    {
        if (!marker.Exists) return false;
        Show();
        return true;
    }
}
