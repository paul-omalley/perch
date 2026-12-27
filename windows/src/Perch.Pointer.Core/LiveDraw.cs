namespace Perch.Pointer.Core;

// Live draw: ink on a transparent overlay while the apps underneath keep running, with laser ink that fades and numbered step stamps. Points are screen
// pixels from the display's top left corner and times are seconds on any steady clock. Pure; docs/live-draw.md.

/// <summary>What the overlay is doing: not there, taking the mouse to draw, or letting every click through with the ink left on screen.</summary>
public enum LiveDrawMode { Off, Draw, ClickThrough }

public static class LiveDrawModes
{
    /// <summary>Start or end live draw (it starts drawing).</summary>
    public static LiveDrawMode Toggle(LiveDrawMode mode) => mode == LiveDrawMode.Off ? LiveDrawMode.Draw : LiveDrawMode.Off;

    /// <summary>Switch between drawing and clicking through. From off it starts drawing.</summary>
    public static LiveDrawMode ToggleThrough(LiveDrawMode mode) => mode == LiveDrawMode.Draw ? LiveDrawMode.ClickThrough : LiveDrawMode.Draw;
}

/// <summary>A numbered circle.</summary>
public sealed record StepStamp(PointD At, int Number, RGBA Colour);

/// <summary>One thing on the overlay: a stroke or a stamp. <see cref="DiesAt"/> is null for ink that stays.</summary>
public sealed record LiveItem(DrawStroke? Stroke, StepStamp? Stamp, double? DiesAt);

public sealed class LiveInk
{
    public const double MinLaserSeconds = 1.5, MaxLaserSeconds = 4, DefaultLaserSeconds = 2.5;
    /// <summary>The last part of a laser stroke's life, over which it fades out.</summary>
    public const double FadeSeconds = 0.6;
    public const double StampRadius = 18;

    private readonly List<LiveItem> items = new();
    private readonly List<List<LiveItem>> undo = new();       // each entry: what was added (one) or erased (all)
    private readonly List<bool> wasErase = new();
    private readonly DrawingModel builder = new();

    public bool Laser { get; set; }
    public double LaserSeconds { get; set; } = DefaultLaserSeconds;
    public IReadOnlyList<LiveItem> Items => items;
    public bool IsDrawing => builder.IsDrawing;
    /// <summary>Something is fading, so the overlay has to keep repainting.</summary>
    public bool HasLaserInk => items.Any(i => i.DiesAt != null);

    /// <summary>The number the next stamp gets: one more than the highest showing, so undo and erase give numbers back.</summary>
    public int NextStamp => items.Where(i => i.Stamp != null).Select(i => i.Stamp!.Number).DefaultIfEmpty(0).Max() + 1;

    public void Begin(PointD at, PenState pen, StrokeKind kind) => builder.Begin(at, pen, kind);
    public void SetKind(StrokeKind kind) => builder.SetKind(kind);
    public void Move(PointD to) => builder.Move(to);
    public DrawStroke? Preview() => builder.Preview();
    public void Cancel() => builder.Cancel();

    /// <summary>Finish the stroke in progress. A laser stroke's time starts now.</summary>
    public void End(double now)
    {
        if (builder.End() is not { } stroke) return;
        builder.Undo();                                        // the builder only makes strokes; this class keeps them
        Add(new LiveItem(stroke, null, Laser ? now + Math.Clamp(LaserSeconds, MinLaserSeconds, MaxLaserSeconds) : null));
    }

    /// <summary>Put the next numbered circle down. Stamps stay, whatever the ink does.</summary>
    public StepStamp Stamp(PointD at, RGBA colour)
    {
        var stamp = new StepStamp(at, NextStamp, new RGBA(colour.R, colour.G, colour.B, 1));
        Add(new LiveItem(null, stamp, null));
        return stamp;
    }

    /// <summary>How solid an item is now, 0 to 1 (before the highlighter's own opacity).</summary>
    public static double Opacity(LiveItem item, double now) => item.DiesAt is { } end ? Math.Clamp((end - now) / FadeSeconds, 0, 1) : 1;

    /// <summary>Drop laser ink that has faded away, from the screen and from what undo could bring back. True when something on screen went.</summary>
    public bool Expire(double now)
    {
        bool Dead(LiveItem i) => i.DiesAt is { } end && end <= now;
        var went = items.RemoveAll(Dead) > 0;
        for (var i = undo.Count - 1; i >= 0; i--)
        {
            undo[i].RemoveAll(Dead);
            if (undo[i].Count == 0) { undo.RemoveAt(i); wasErase.RemoveAt(i); }
        }
        return went;
    }

    private void Add(LiveItem item) { items.Add(item); undo.Add(new() { item }); wasErase.Add(false); }

    public bool Undo()
    {
        if (undo.Count == 0) return false;
        var entry = undo[^1]; var erase = wasErase[^1];
        undo.RemoveAt(undo.Count - 1); wasErase.RemoveAt(wasErase.Count - 1);
        if (erase) items.InsertRange(0, entry);
        else items.Remove(entry[0]);
        return true;
    }

    public bool EraseAll()
    {
        if (items.Count == 0) return false;
        undo.Add(new(items)); wasErase.Add(true);
        items.Clear();
        return true;
    }
}

public enum LiveKey { None, Leave, ClickThrough, ToggleLaser, ToggleStamp, Draw }

public static class LiveKeyMap
{
    /// <summary>
    /// What a key does while drawing live. Space clicks through, L is laser ink, N is the step stamp; the colours, widths, undo, erase and Escape are Draw's.
    /// Draw's board, text, copy, save and centre keys do nothing here. <see cref="LiveKey.Draw"/> means: do what <paramref name="command"/> says.
    /// </summary>
    public static LiveKey For(string key, bool control, bool shift, bool alt, out DrawCommand command)
    {
        command = new DrawCommand(DrawCommandKind.None);
        if (!control && !alt)
        {
            if (key == "Space") return LiveKey.ClickThrough;
            if (key == "L") return LiveKey.ToggleLaser;
            if (key == "N") return LiveKey.ToggleStamp;
        }
        var c = DrawKeyMap.Command(key, control, shift, alt);
        if (c.Kind == DrawCommandKind.Leave) return LiveKey.Leave;
        if (c.Kind is DrawCommandKind.Colour or DrawCommandKind.WidthDown or DrawCommandKind.WidthUp or DrawCommandKind.EraseAll or DrawCommandKind.Undo)
        {
            command = c;
            return LiveKey.Draw;
        }
        return LiveKey.None;
    }
}
