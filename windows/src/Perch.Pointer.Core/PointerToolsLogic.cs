namespace Perch.Pointer.Core;

// The rules behind Auto Hide Cursor's safety and Mouse Jump's behaviour, with the Windows calls behind small interfaces so they are tested anywhere.

// ---- Auto Hide Cursor: hiding the pointer must always be undone

/// <summary>The pointer hidden and shown, as the Windows side does it (the standard cursors swapped for a transparent one, and put back from the user's own scheme).</summary>
public interface ICursorBackend
{
    void HideAll();
    void RestoreAll();
}

/// <summary>A note left on disk while the pointer is hidden, so a Perch that was killed or crashed can bring the pointer back the next time it starts.</summary>
public interface ICursorMarker
{
    bool Exists { get; }
    void Write();
    void Clear();
}

/// <summary>
/// Hides and shows the pointer, and guarantees it comes back: the marker is written before anything is hidden and removed only after the pointer is
/// shown again, so a crash while hidden is always repaired at the next start.
/// </summary>
public sealed class CursorHider
{
    private readonly ICursorBackend backend;
    private readonly ICursorMarker marker;

    public CursorHider(ICursorBackend backend, ICursorMarker marker) { this.backend = backend; this.marker = marker; }

    /// <summary>True while Perch is keeping the pointer hidden.</summary>
    public bool IsHidden { get; private set; }

    /// <summary>Hide the pointer. If hiding fails part way, whatever was done is undone and false is returned.</summary>
    public bool Hide()
    {
        if (IsHidden) return true;
        marker.Write();                         // first, so a crash after this point is always repaired
        try { backend.HideAll(); }
        catch
        {
            try { Show(); } catch { /* the marker stays, so the next start puts it right */ }
            return false;
        }
        IsHidden = true;
        return true;
    }

    /// <summary>Show the pointer again. Safe to call at any time, any number of times. If putting it back fails the marker stays, so the next start tries again.</summary>
    public void Show()
    {
        backend.RestoreAll();
        IsHidden = false;
        marker.Clear();
    }

    /// <summary>At start: if a previous Perch left the marker (it was killed or crashed with the pointer hidden), put the pointer back and clear it. True when that happened.</summary>
    public bool RecoverFromLastRun()
    {
        if (!marker.Exists) return false;
        Show();
        return true;
    }
}

// ---- Mouse Jump

/// <summary>One display as Mouse Jump sees it: where it is (virtual desktop pixels), its name, and its scale (1.0 is 96 dpi).</summary>
public sealed record JumpDisplay(RectD Bounds, string Name, double Scale);

/// <summary>What the map window is asked to show.</summary>
public sealed record JumpPlan(JumpMap Map, IReadOnlyList<JumpDisplay> Displays, PointD? PointerOnMap, int AnchorIndex, bool WantPreviews);

/// <summary>The window that shows the map. The real one is WPF; the controller only needs these two calls.</summary>
public interface IJumpView
{
    void Show(JumpPlan plan);
    void Close();
}

/// <summary>Moves the real pointer.</summary>
public interface IPointerMover
{
    void MoveTo(PointD position);
}

/// <summary>
/// What Mouse Jump does, without any window: open the map on the display the pointer is on, move the pointer to a clicked spot or to the middle of a
/// display chosen by number (1 to 9), and close on Esc or when the window loses the focus.
/// </summary>
public sealed class MouseJumpController
{
    private readonly IJumpView view;
    private readonly IPointerMover mover;
    private readonly Func<IReadOnlyList<JumpDisplay>> displays;
    private readonly Func<PointD> pointer;
    private IReadOnlyList<JumpDisplay> shown = Array.Empty<JumpDisplay>();
    private JumpMap? map;

    public MouseJumpController(IJumpView view, IPointerMover mover, Func<IReadOnlyList<JumpDisplay>> displays, Func<PointD> pointer)
    {
        this.view = view; this.mover = mover; this.displays = displays; this.pointer = pointer;
    }

    public bool IsShowing { get; private set; }

    public void Toggle(PointerToolsSettings settings) { if (IsShowing) Close(); else Show(settings); }

    /// <summary>Open the map centred on the display the pointer is on. Does nothing when Windows reports no displays.</summary>
    public bool Show(PointerToolsSettings settings)
    {
        Close();
        var list = displays();
        if (list.Count == 0) return false;
        var here = pointer();
        var anchor = 0;
        for (var i = 0; i < list.Count; i++) if (Contains(list[i].Bounds, here)) { anchor = i; break; }
        // The map is as wide as asked, as a share of the display it opens on, measured in device independent units (never narrower than 320).
        var a = list[anchor];
        var width = Math.Max(320, a.Bounds.Width / Math.Max(a.Scale, 0.5) * Math.Clamp(settings.JumpMapWidth, 0.3, 0.9));
        map = JumpMap.Layout(list.Select(d => d.Bounds).ToList(), width);
        shown = list;
        IsShowing = true;
        view.Show(new JumpPlan(map, list, map.MapPoint(here), anchor, settings.JumpPreviews));
        return true;
    }

    public void Close()
    {
        if (!IsShowing) return;
        IsShowing = false;
        map = null;
        view.Close();
    }

    /// <summary>A click on the map (in the map's own units). Moves the pointer there and closes; a click between displays does nothing.</summary>
    public bool Pick(PointD mapPoint)
    {
        if (!IsShowing || map?.RealPoint(mapPoint) is not { } real) return false;
        mover.MoveTo(real);
        Close();
        return true;
    }

    /// <summary>A number key, 1 to 9: jump to the middle of that display.</summary>
    public bool PressDigit(int digit)
    {
        if (!IsShowing || digit < 1 || digit > 9 || digit > shown.Count) return false;
        var r = shown[digit - 1].Bounds;
        mover.MoveTo(r.Centre);
        Close();
        return true;
    }

    public void PressEscape() => Close();

    /// <summary>The window lost the focus (a click outside it, or another window came forward).</summary>
    public void Deactivated() => Close();

    private static bool Contains(RectD r, PointD p) => p.X >= r.MinX && p.X < r.MaxX && p.Y >= r.MinY && p.Y < r.MaxY;
}
