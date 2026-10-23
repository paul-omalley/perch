using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The drawing model: strokes and shapes from drag points, undo, erase, the boards, the highlighter and the keys.</summary>
public class DrawingModelTests
{
    private static PenState Pen(Action<ZoomToolsSettings>? tweak = null)
    {
        var s = new ZoomToolsSettings();
        tweak?.Invoke(s);
        return new PenState(s);
    }

    private static DrawStroke Draw(DrawingModel m, StrokeKind kind, PenState pen, params (double X, double Y)[] points)
    {
        m.Begin(new PointD(points[0].X, points[0].Y), pen, kind);
        foreach (var p in points.Skip(1)) m.Move(new PointD(p.X, p.Y));
        return m.End()!;
    }

    [Fact]
    public void AFreehandStrokeFollowsTheDragInThePenColourAndWidth()
    {
        var m = new DrawingModel();
        var pen = Pen(s => { s.PenWidth = 6; s.PenColor = new RGBA(0, 0, 1); });
        var stroke = Draw(m, StrokeKind.Freehand, pen, (0, 0), (5, 5), (10, 0));
        Assert.Equal(StrokeKind.Freehand, stroke.Kind);
        Assert.Equal(3, stroke.Lines[0].Count);
        Assert.Equal(6, stroke.Width);
        Assert.Equal(1, stroke.Colour.B);
        Assert.Equal(1, stroke.Alpha);
        Assert.Equal(1, m.Count);
        Assert.False(m.IsDrawing);
    }

    [Fact]
    public void AClickMakesADotAndRepeatedPointsAreNotStored()
    {
        var m = new DrawingModel();
        var dot = Draw(m, StrokeKind.Freehand, Pen(), (4, 4));
        Assert.Equal(2, dot.Lines[0].Count);
        Assert.Equal(dot.Lines[0][0], dot.Lines[0][1]);
        m.Begin(new PointD(0, 0), Pen(), StrokeKind.Freehand);
        m.Move(new PointD(0, 0)); m.Move(new PointD(0, 0)); m.Move(new PointD(1, 1));
        Assert.Equal(2, m.End()!.Lines[0].Count);
    }

    [Fact]
    public void ThePenWidthIsInScreenPixelsWhateverTheZoom()
    {
        var m = new DrawingModel();
        m.Begin(new PointD(0, 0), Pen(s => s.PenWidth = 8), StrokeKind.Line, unitsPerPixel: 0.25);        // zoomed 4x
        m.Move(new PointD(10, 0));
        Assert.Equal(2, m.End()!.Width);
    }

    [Fact]
    public void ALineIsItsTwoEnds()
    {
        var lines = ShapeBuilder.Lines(StrokeKind.Line, new PointD(1, 2), new PointD(30, 40), 4);
        Assert.Single(lines);
        Assert.Equal(new[] { new PointD(1, 2), new PointD(30, 40) }, lines[0]);
    }

    [Fact]
    public void ARectangleIsFourCornersClosedAndWorksInAnyDirection()
    {
        var up = ShapeBuilder.Lines(StrokeKind.Rectangle, new PointD(10, 20), new PointD(0, 0), 4)[0];
        Assert.Equal(5, up.Count);
        Assert.Equal(up[0], up[4]);
        Assert.Equal(new[] { 10.0, 0.0, 0.0, 10.0, 10.0 }, up.Select(p => p.X));
        Assert.Equal(new[] { 20.0, 20.0, 0.0, 0.0, 20.0 }, up.Select(p => p.Y));
    }

    [Fact]
    public void AnEllipseFitsItsBoundingBoxAndCloses()
    {
        var pts = ShapeBuilder.Lines(StrokeKind.Ellipse, new PointD(0, 0), new PointD(100, 50), 4)[0];
        Assert.Equal(ShapeBuilder.EllipseSegments + 1, pts.Count);
        Assert.Equal(pts[0].X, pts[^1].X, 6);
        Assert.Equal(pts[0].Y, pts[^1].Y, 6);
        Assert.Equal(100, pts.Max(p => p.X), 6);
        Assert.Equal(0, pts.Min(p => p.X), 6);
        Assert.Equal(50, pts.Max(p => p.Y), 6);
        Assert.Equal(0, pts.Min(p => p.Y), 6);
        Assert.All(pts, p => Assert.True(Math.Pow((p.X - 50) / 50, 2) + Math.Pow((p.Y - 25) / 25, 2) <= 1 + 1e-9));
    }

    [Fact]
    public void AnArrowIsAShaftAndTwoWingsAtTheTip()
    {
        var lines = ShapeBuilder.Lines(StrokeKind.Arrow, new PointD(0, 0), new PointD(200, 0), 4);
        Assert.Equal(2, lines.Count);
        Assert.Equal(new[] { new PointD(0, 0), new PointD(200, 0) }, lines[0]);
        var head = lines[1];
        Assert.Equal(3, head.Count);
        Assert.Equal(new PointD(200, 0), head[1]);
        Assert.True(head[0].X < 200 && head[2].X < 200);                  // the wings sweep back along the shaft
        Assert.Equal(-head[0].Y, head[2].Y, 6);                           // and are mirror images
        Assert.NotEqual(0, head[0].Y);
        Assert.Equal(head[0].Distance(head[1]), head[2].Distance(head[1]), 6);
    }

    [Fact]
    public void AShortArrowKeepsItsHeadInProportionAndATinyOneIsJustAShaft()
    {
        var short1 = ShapeBuilder.Lines(StrokeKind.Arrow, new PointD(0, 0), new PointD(10, 0), 4);
        Assert.True(short1[1][0].Distance(new PointD(10, 0)) <= 6.0 + 1e-9);
        Assert.Single(ShapeBuilder.Lines(StrokeKind.Arrow, new PointD(5, 5), new PointD(5, 5.2), 4));
    }

    [Fact]
    public void TheKeysHeldChooseTheShape()
    {
        Assert.Equal(StrokeKind.Freehand, ShapeBuilder.KindFor(false, false, false));
        Assert.Equal(StrokeKind.Line, ShapeBuilder.KindFor(true, false, false));
        Assert.Equal(StrokeKind.Rectangle, ShapeBuilder.KindFor(false, true, false));
        Assert.Equal(StrokeKind.Ellipse, ShapeBuilder.KindFor(false, false, true));
        Assert.Equal(StrokeKind.Arrow, ShapeBuilder.KindFor(true, true, false));
        Assert.Equal(StrokeKind.Ellipse, ShapeBuilder.KindFor(true, false, true));
    }

    [Fact]
    public void TheToolCanChangePartWayThroughADrag()
    {
        var m = new DrawingModel();
        m.Begin(new PointD(0, 0), Pen(), StrokeKind.Freehand);
        m.Move(new PointD(3, 9)); m.Move(new PointD(20, 10));
        Assert.Equal(3, m.Preview()!.Lines[0].Count);
        m.SetKind(StrokeKind.Rectangle);
        var rect = m.Preview()!;
        Assert.Equal(StrokeKind.Rectangle, rect.Kind);
        Assert.Equal(new PointD(20, 10), rect.Lines[0][2]);               // made from the two ends of the drag
        Assert.Equal(StrokeKind.Rectangle, m.End()!.Kind);
        Assert.Equal(1, m.Count);
    }

    [Fact]
    public void ACancelledDragLeavesNothingBehind()
    {
        var m = new DrawingModel();
        m.Begin(new PointD(0, 0), Pen(), StrokeKind.Line);
        Assert.True(m.IsDrawing);
        m.Cancel();
        Assert.False(m.IsDrawing);
        Assert.Null(m.Preview());
        Assert.Null(m.End());
        Assert.True(m.IsEmpty);
    }

    [Fact]
    public void UndoHasNoLimit()
    {
        var m = new DrawingModel();
        for (var i = 0; i < 500; i++) Draw(m, StrokeKind.Line, Pen(), (i, 0), (i, 5));
        Assert.Equal(500, m.Count);
        for (var i = 0; i < 500; i++) Assert.True(m.Undo());
        Assert.True(m.IsEmpty);
        Assert.False(m.Undo());
        Assert.False(m.CanUndo);
    }

    [Fact]
    public void UndoTakesBackTextAndStrokesInOrder()
    {
        var m = new DrawingModel();
        Draw(m, StrokeKind.Line, Pen(), (0, 0), (5, 5));
        m.AddText(new DrawText(new PointD(3, 3), "hello", new RGBA(1, 0, 0), 36));
        m.AddText(new DrawText(new PointD(3, 3), "", new RGBA(1, 0, 0), 36));        // nothing typed: nothing added
        Assert.Equal(2, m.Count);
        Assert.Single(m.Texts);
        m.Undo();
        Assert.Empty(m.Texts);
        Assert.Single(m.Strokes);
    }

    [Fact]
    public void EraseRemovesEverythingAndIsUndoneInOneGo()
    {
        var m = new DrawingModel();
        Draw(m, StrokeKind.Line, Pen(), (0, 0), (5, 5));
        Draw(m, StrokeKind.Rectangle, Pen(), (0, 0), (5, 5));
        m.AddText(new DrawText(new PointD(1, 1), "x", new RGBA(0, 0, 0), 20));
        Assert.True(m.EraseAll());
        Assert.True(m.IsEmpty);
        Assert.False(m.EraseAll());                        // nothing left to erase, and no empty step to undo
        Assert.True(m.Undo());
        Assert.Equal(3, m.Count);
        Assert.Equal(StrokeKind.Line, ((DrawStroke)m.Items[0]).Kind);       // the order is kept
        Assert.IsType<DrawText>(m.Items[2]);
        Assert.True(m.Undo());                              // now the text goes, as before the erase
        Assert.Equal(2, m.Count);
    }

    [Fact]
    public void TheBoardTogglesBetweenPictureWhiteAndBlack()
    {
        var m = new DrawingModel();
        Assert.Equal(BoardKind.Picture, m.Board);
        Assert.Equal(BoardKind.White, m.ToggleWhiteboard());
        Assert.Equal(BoardKind.Picture, m.ToggleWhiteboard());
        Assert.Equal(BoardKind.Black, m.ToggleBlackboard());
        Assert.Equal(BoardKind.White, m.ToggleWhiteboard());          // straight from one board to the other
        Assert.Equal(BoardKind.Black, m.ToggleBlackboard());
        Assert.Equal(BoardKind.Picture, m.ToggleBlackboard());
    }

    [Fact]
    public void ChangingTheBoardKeepsTheDrawing()
    {
        var m = new DrawingModel();
        Draw(m, StrokeKind.Line, Pen(), (0, 0), (5, 5));
        m.ToggleWhiteboard();
        Assert.Equal(1, m.Count);
    }

    [Fact]
    public void TheHighlighterIsTranslucentAndWider()
    {
        var m = new DrawingModel();
        var pen = Pen(s => { s.HighlighterOpacity = 0.4; s.PenWidth = 4; });
        Assert.Equal(1, pen.Alpha);
        pen.Highlighter = true;
        Assert.Equal(0.4, pen.Alpha);
        Assert.True(pen.StrokeWidth > pen.Width);
        var stroke = Draw(m, StrokeKind.Freehand, pen, (0, 0), (50, 0));
        Assert.Equal(0.4, stroke.Alpha);
        Assert.Equal(pen.StrokeWidth, stroke.Width);
        pen.Highlighter = false;
        Assert.Equal(1, Draw(m, StrokeKind.Freehand, pen, (0, 0), (50, 0)).Alpha);
    }

    [Fact]
    public void AStrokeKeepsTheColourItWasMadeWith()
    {
        var m = new DrawingModel();
        var pen = Pen();
        var first = Draw(m, StrokeKind.Line, pen, (0, 0), (5, 5));
        pen.Colour = new RGBA(0, 1, 0);
        var second = Draw(m, StrokeKind.Line, pen, (0, 0), (5, 5));
        Assert.Equal(1, first.Colour.R);
        Assert.Equal(1, second.Colour.G);
    }

    [Fact]
    public void WidthAndTextSizeStepInAndOutAndStopAtTheLimits()
    {
        Assert.Equal(5, PenState.StepWidth(4, 1));
        Assert.Equal(12, PenState.StepWidth(10, 1));
        Assert.Equal(1, PenState.StepWidth(1, -1));
        Assert.Equal(40, PenState.StepWidth(40, 1));
        Assert.Equal(40, PenState.StepWidth(39, 1));
        Assert.Equal(40, PenState.StepTextSize(36, 1));
        Assert.Equal(12, PenState.StepTextSize(12, -1));
        Assert.Equal(200, PenState.StepTextSize(199, 1));
        var pen = Pen();
        pen.StepWidth(1); pen.StepTextSize(-1);
        Assert.Equal(5, pen.Width);
        Assert.True(pen.TextSize < 36);
    }

    [Fact]
    public void ThePenStartsFromTheSettingsHeldToTheirLimits()
    {
        var pen = Pen(s => { s.PenWidth = 900; s.TextSize = 1; s.PenColor = new RGBA(0, 0, 1, 0.2); });
        Assert.Equal(40, pen.Width);
        Assert.Equal(12, pen.TextSize);
        Assert.Equal(1, pen.Colour.A);
        Assert.False(pen.Highlighter);
    }

    // ---- the keys (the Windows map in docs/zoomit.md)

    [Theory]
    [InlineData("R", 1, 0.12, 0.10)]
    [InlineData("G", 0.10, 0.78, 0.25)]
    [InlineData("B", 0.13, 0.42, 1)]
    [InlineData("O", 1, 0.58, 0.10)]
    [InlineData("Y", 1, 0.90, 0.10)]
    [InlineData("P", 1, 0.45, 0.75)]
    public void TheColourKeysPickTheirColours(string key, double r, double g, double b)
    {
        var plain = DrawKeyMap.Command(key, false, false, false);
        Assert.Equal(DrawCommandKind.Colour, plain.Kind);
        Assert.False(plain.Highlighter);
        Assert.Equal((r, g, b), (plain.Colour!.R, plain.Colour.G, plain.Colour.B));
        var highlighter = DrawKeyMap.Command(key, false, true, false);
        Assert.True(highlighter.Highlighter);
        Assert.Equal(DrawCommandKind.Colour, highlighter.Kind);
    }

    [Theory]
    [InlineData("OemOpenBrackets", DrawCommandKind.WidthDown)]
    [InlineData("OemCloseBrackets", DrawCommandKind.WidthUp)]
    [InlineData("E", DrawCommandKind.EraseAll)]
    [InlineData("W", DrawCommandKind.Whiteboard)]
    [InlineData("K", DrawCommandKind.Blackboard)]
    [InlineData("T", DrawCommandKind.TextTool)]
    [InlineData("Space", DrawCommandKind.CentrePointer)]
    [InlineData("Escape", DrawCommandKind.Leave)]
    [InlineData("F5", DrawCommandKind.None)]
    [InlineData("Q", DrawCommandKind.None)]
    public void TheOtherKeysDoTheirJob(string key, DrawCommandKind kind) => Assert.Equal(kind, DrawKeyMap.Command(key, false, false, false).Kind);

    [Theory]
    [InlineData("Z", DrawCommandKind.Undo)]
    [InlineData("C", DrawCommandKind.Copy)]
    [InlineData("S", DrawCommandKind.Save)]
    [InlineData("R", DrawCommandKind.None)]
    public void ControlKeysUndoCopyAndSave(string key, DrawCommandKind kind) => Assert.Equal(kind, DrawKeyMap.Command(key, true, false, false).Kind);

    [Fact]
    public void WhileTypingTextOnlyEscapeReturnAndTheControlKeysAct()
    {
        Assert.Equal(DrawCommandKind.None, DrawKeyMap.Command("R", false, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.None, DrawKeyMap.Command("E", false, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.None, DrawKeyMap.Command("Space", false, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.Finish, DrawKeyMap.Command("Escape", false, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.Finish, DrawKeyMap.Command("Return", false, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.Undo, DrawKeyMap.Command("Z", true, false, false, typingText: true).Kind);
        Assert.Equal(DrawCommandKind.Copy, DrawKeyMap.Command("C", true, false, false, typingText: true).Kind);
    }

    [Fact]
    public void AltWithALetterDoesNothingSoTheAltWheelIsFree()
    {
        Assert.Equal(DrawCommandKind.None, DrawKeyMap.Command("R", false, false, true).Kind);
        Assert.Equal("red", DrawKeyMap.ColourName("R"));
    }
}
