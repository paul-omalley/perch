namespace Perch.Pointer.Core;

// The drawing model for Draw: strokes, the shapes made from drag points, text, undo, erase, the whiteboard and blackboard, and the highlighter. All of it is in
// picture pixels (the snapshot's pixels), so it does not depend on the zoom, and none of it touches Windows.

public enum StrokeKind { Freehand, Line, Rectangle, Ellipse, Arrow }

/// <summary>One thing drawn: a coloured stroke made of one or more polylines (a freehand line, a straight line, a rectangle or ellipse outline, an arrow).</summary>
public sealed record DrawStroke(StrokeKind Kind, IReadOnlyList<IReadOnlyList<PointD>> Lines, RGBA Colour, double Alpha, double Width, bool Closed);

/// <summary>Text placed on the picture (the pen colour, at a chosen size). The point is the top left of the first line.</summary>
public sealed record DrawText(PointD At, string Text, RGBA Colour, double Size);

/// <summary>What the board behind the strokes is: the picture itself, a white board or a black board.</summary>
public enum BoardKind { Picture, White, Black }

/// <summary>Straight shapes made from the two ends of a drag.</summary>
public static class ShapeBuilder
{
    public const int EllipseSegments = 72;

    /// <summary>The drawing tool for the keys held while dragging. Arrow is Shift plus the rectangle key (Control); Control alone is a rectangle; Tab is an ellipse; Shift alone is a straight line.</summary>
    public static StrokeKind KindFor(bool shift, bool control, bool tab)
    {
        if (shift && control) return StrokeKind.Arrow;
        if (control) return StrokeKind.Rectangle;
        if (tab) return StrokeKind.Ellipse;
        if (shift) return StrokeKind.Line;
        return StrokeKind.Freehand;
    }

    public static IReadOnlyList<IReadOnlyList<PointD>> Lines(StrokeKind kind, PointD start, PointD end, double penWidth)
    {
        switch (kind)
        {
            case StrokeKind.Line:
                return new[] { (IReadOnlyList<PointD>)new[] { start, end } };
            case StrokeKind.Rectangle:
                return new[] { (IReadOnlyList<PointD>)new[] { start, new PointD(end.X, start.Y), end, new PointD(start.X, end.Y), start } };
            case StrokeKind.Ellipse:
            {
                var cx = (start.X + end.X) / 2; var cy = (start.Y + end.Y) / 2;
                var rx = Math.Abs(end.X - start.X) / 2; var ry = Math.Abs(end.Y - start.Y) / 2;
                var pts = new List<PointD>(EllipseSegments + 1);
                for (var i = 0; i <= EllipseSegments; i++)
                {
                    var a = 2 * Math.PI * i / EllipseSegments;
                    pts.Add(new PointD(cx + rx * Math.Cos(a), cy + ry * Math.Sin(a)));
                }
                return new[] { (IReadOnlyList<PointD>)pts };
            }
            case StrokeKind.Arrow:
            {
                var dx = end.X - start.X; var dy = end.Y - start.Y;
                var len = Math.Sqrt(dx * dx + dy * dy);
                var shaft = (IReadOnlyList<PointD>)new[] { start, end };
                if (len < 1) return new[] { shaft };
                var head = Math.Min(Math.Max(14, penWidth * 4), len * 0.6);
                var ux = dx / len; var uy = dy / len;
                const double spread = 28 * Math.PI / 180;
                PointD Wing(double sign)
                {
                    var c = Math.Cos(sign * spread); var s = Math.Sin(sign * spread);
                    // Turn the way back along the shaft by the spread, either side.
                    var bx = -ux * c + uy * s; var by = -uy * c - ux * s;
                    return new PointD(end.X + bx * head, end.Y + by * head);
                }
                return new[] { shaft, new PointD[] { Wing(1), end, Wing(-1) } };
            }
            default:
                return new[] { (IReadOnlyList<PointD>)new[] { start, end } };
        }
    }
}

/// <summary>The pen state: colour, whether it is the highlighter, width and text size. Mutated by the keys.</summary>
public sealed class PenState
{
    public RGBA Colour { get; set; }
    public bool Highlighter { get; set; }
    public double Width { get; set; }
    public double TextSize { get; set; }
    public double HighlighterOpacity { get; set; }

    public PenState(ZoomToolsSettings settings)
    {
        var s = settings.Clamped();
        Colour = new RGBA(s.PenColor.R, s.PenColor.G, s.PenColor.B, 1);
        Width = s.PenWidth; TextSize = s.TextSize; HighlighterOpacity = s.HighlighterOpacity;
    }

    /// <summary>The alpha of a stroke made now: the highlighter's opacity, else solid.</summary>
    public double Alpha => Highlighter ? HighlighterOpacity : 1;

    /// <summary>A highlighter is wider than the pen, so it covers a line of text.</summary>
    public double StrokeWidth => Highlighter ? Math.Min(ZoomToolsSettings.MaxPenWidth * 2, Math.Max(Width * 3, 14)) : Width;

    /// <summary>The next width in or out: one pixel at a time while thin, two when thick.</summary>
    public static double StepWidth(double width, int direction)
    {
        var step = width < 10 ? 1 : 2;
        return Math.Clamp(width + direction * step, ZoomToolsSettings.MinPenWidth, ZoomToolsSettings.MaxPenWidth);
    }

    public void StepWidth(int direction) => Width = StepWidth(Width, direction);

    /// <summary>The next text size in or out: about one eighth of the size, at least 2 pixels.</summary>
    public static double StepTextSize(double size, int direction)
    {
        var step = Math.Max(2, Math.Round(size / 8));
        return Math.Clamp(size + direction * step, ZoomToolsSettings.MinTextSize, ZoomToolsSettings.MaxTextSize);
    }

    public void StepTextSize(int direction) => TextSize = StepTextSize(TextSize, direction);
}

/// <summary>
/// The drawing itself: every stroke and text in the order they were made, the board, and an unlimited undo. Erase removes everything at once and is undone in
/// one go too. Pure.
/// </summary>
public sealed class DrawingModel
{
    private abstract record Op;
    private sealed record Added(object Item) : Op;
    private sealed record Erased(List<object> Items) : Op;

    private readonly List<object> items = new();
    private readonly List<Op> undo = new();
    private StrokeKind? activeKind;
    private PointD activeStart;
    private List<PointD>? activePoints;
    private RGBA activeColour = new(1, 0, 0, 1);
    private double activeAlpha = 1, activeWidth = 4;

    public BoardKind Board { get; private set; } = BoardKind.Picture;

    /// <summary>Everything drawn, oldest first (strokes and texts).</summary>
    public IReadOnlyList<object> Items => items;
    public IEnumerable<DrawStroke> Strokes => items.OfType<DrawStroke>();
    public IEnumerable<DrawText> Texts => items.OfType<DrawText>();
    public int Count => items.Count;
    public bool IsEmpty => items.Count == 0;
    public bool CanUndo => undo.Count > 0;
    public bool IsDrawing => activeKind != null;

    // ---- a stroke in progress

    /// <summary>Start a stroke at a point with the pen as it is now. <paramref name="unitsPerPixel"/> is how many picture pixels one screen pixel is (1 over the zoom level), so a 4 pixel pen is 4 pixels on the screen at any zoom.</summary>
    public void Begin(PointD at, PenState pen, StrokeKind kind, double unitsPerPixel = 1)
    {
        activeKind = kind; activeStart = at; activePoints = new List<PointD> { at };
        activeColour = new RGBA(pen.Colour.R, pen.Colour.G, pen.Colour.B, 1); activeAlpha = pen.Alpha; activeWidth = pen.StrokeWidth * unitsPerPixel;
    }

    /// <summary>The tool can change while dragging (hold a key part way): the shape is made again from the ends of the drag.</summary>
    public void SetKind(StrokeKind kind) { if (activeKind != null) activeKind = kind; }

    /// <summary>Add a point to the drag. A freehand stroke grows; a shape follows the pointer.</summary>
    public void Move(PointD to)
    {
        if (activePoints == null) return;
        var last = activePoints[^1];
        if (last == to) return;
        activePoints.Add(to);
        if (activePoints.Count > 20000) activePoints.RemoveRange(1, activePoints.Count / 2);       // never grows without bound
    }

    /// <summary>The stroke as it stands (for drawing while the button is down), or null when none is being drawn.</summary>
    public DrawStroke? Preview()
    {
        if (activeKind is not { } kind || activePoints == null) return null;
        return Make(kind);
    }

    private DrawStroke Make(StrokeKind kind)
    {
        var end = activePoints![^1];
        if (kind == StrokeKind.Freehand)
        {
            // A single click makes a dot: two equal points drawn with round caps.
            var pts = activePoints.Count == 1 ? new List<PointD> { activePoints[0], activePoints[0] } : new List<PointD>(activePoints);
            return new DrawStroke(kind, new[] { (IReadOnlyList<PointD>)pts }, activeColour, activeAlpha, activeWidth, false);
        }
        var lines = ShapeBuilder.Lines(kind, activeStart, end, activeWidth);
        return new DrawStroke(kind, lines, activeColour, activeAlpha, activeWidth, kind is StrokeKind.Rectangle or StrokeKind.Ellipse);
    }

    /// <summary>Finish the stroke: it joins the drawing and can be undone. Returns it, or null when none was in progress.</summary>
    public DrawStroke? End()
    {
        if (activeKind is not { } kind || activePoints == null) return null;
        var stroke = Make(kind);
        activeKind = null; activePoints = null;
        Add(stroke);
        return stroke;
    }

    /// <summary>Drop a stroke in progress without keeping it.</summary>
    public void Cancel() { activeKind = null; activePoints = null; }

    // ---- text

    public void AddText(DrawText text)
    {
        if (string.IsNullOrEmpty(text.Text)) return;
        Add(text);
    }

    private void Add(object item) { items.Add(item); undo.Add(new Added(item)); }

    // ---- undo, erase, the board

    /// <summary>Take back the last thing done: the last stroke or text, or an erase of everything. False when there is nothing to undo.</summary>
    public bool Undo()
    {
        if (undo.Count == 0) return false;
        var op = undo[^1];
        undo.RemoveAt(undo.Count - 1);
        switch (op)
        {
            case Added a: { var at = items.FindLastIndex(x => ReferenceEquals(x, a.Item)); if (at >= 0) items.RemoveAt(at); break; }
            case Erased e: items.InsertRange(0, e.Items); break;
        }
        return true;
    }

    /// <summary>Erase every stroke and text (undoable). False when there was nothing to erase.</summary>
    public bool EraseAll()
    {
        if (items.Count == 0) return false;
        undo.Add(new Erased(new List<object>(items)));
        items.Clear();
        return true;
    }

    /// <summary>W: the picture becomes a white board; again, back to the picture. Switching from the other board goes straight to this one.</summary>
    public BoardKind ToggleWhiteboard() => Board = Board == BoardKind.White ? BoardKind.Picture : BoardKind.White;

    /// <summary>K: the same, for a black board.</summary>
    public BoardKind ToggleBlackboard() => Board = Board == BoardKind.Black ? BoardKind.Picture : BoardKind.Black;
}

/// <summary>The meaning of the keys while drawing (the Windows map in docs/zoomit.md). Names are WPF's Key names ("R", "OemOpenBrackets", "Escape").</summary>
public enum DrawCommandKind
{
    None, Colour, WidthDown, WidthUp, EraseAll, Undo, Whiteboard, Blackboard, TextTool, CentrePointer, Leave, Copy, Save, Finish,
}

public sealed record DrawCommand(DrawCommandKind Kind, RGBA? Colour = null, bool Highlighter = false);

public static class DrawKeyMap
{
    /// <summary>The colours of R G B O Y P (the same six as the Mac's palette).</summary>
    public static readonly IReadOnlyDictionary<string, RGBA> Colours = new Dictionary<string, RGBA>
    {
        ["R"] = new(1, 0.12, 0.10), ["G"] = new(0.10, 0.78, 0.25), ["B"] = new(0.13, 0.42, 1), ["O"] = new(1, 0.58, 0.10), ["Y"] = new(1, 0.90, 0.10), ["P"] = new(1, 0.45, 0.75),
    };

    public static string ColourName(string key) => key switch { "R" => "red", "G" => "green", "B" => "blue", "O" => "orange", "Y" => "yellow", "P" => "pink", _ => key };

    /// <summary>What a key does while drawing. <paramref name="typingText"/> is true while a text is being typed: then letters go into the text, and only Escape, Return and the Control keys act.</summary>
    public static DrawCommand Command(string key, bool control, bool shift, bool alt, bool typingText = false)
    {
        if (control && !alt)
        {
            return key switch
            {
                "Z" => new DrawCommand(DrawCommandKind.Undo),
                "C" => new DrawCommand(DrawCommandKind.Copy),
                "S" => new DrawCommand(DrawCommandKind.Save),
                _ => new DrawCommand(DrawCommandKind.None),
            };
        }
        if (key == "Escape") return new DrawCommand(typingText ? DrawCommandKind.Finish : DrawCommandKind.Leave);
        if (typingText) return new DrawCommand(key is "Return" or "Enter" ? DrawCommandKind.Finish : DrawCommandKind.None);
        if (alt) return new DrawCommand(DrawCommandKind.None);
        if (Colours.TryGetValue(key, out var colour)) return new DrawCommand(DrawCommandKind.Colour, colour, shift);
        return key switch
        {
            "OemOpenBrackets" => new DrawCommand(DrawCommandKind.WidthDown),
            "OemCloseBrackets" => new DrawCommand(DrawCommandKind.WidthUp),
            "E" => new DrawCommand(DrawCommandKind.EraseAll),
            "W" => new DrawCommand(DrawCommandKind.Whiteboard),
            "K" => new DrawCommand(DrawCommandKind.Blackboard),
            "T" => new DrawCommand(DrawCommandKind.TextTool),
            "Space" => new DrawCommand(DrawCommandKind.CentrePointer),
            _ => new DrawCommand(DrawCommandKind.None),
        };
    }
}
