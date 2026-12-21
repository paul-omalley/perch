namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// The pure part of the teleprompter's "Test capture" (a port of CaptureProbe.swift): which captured pixels count as the test strip and what the counts prove.
/// On Windows the capture is a screen copy (BitBlt from the desktop), which leaves out a window set to WDA_EXCLUDEFROMCAPTURE as Teams, Zoom and OBS do.
/// </summary>
public static class CaptureProbe
{
    public enum Presence { Present, Partial, Absent }
    public enum OutcomeKind { Visible, Hidden, Inconclusive }
    public readonly record struct Outcome(OutcomeKind Kind, bool ExclusionWasOn = false);
    public enum StepKind { CaptureControl, CaptureTest, Done }
    public readonly record struct Step(StepKind Kind, Outcome? Result = null);

    public static bool IsMagenta(byte r, byte g, byte b) => r >= 200 && g <= 80 && b >= 200;

    public static Presence PresenceOf(int matching, int total)
    {
        if (total <= 0) return Presence.Absent;
        var fraction = (double)matching / total;
        if (fraction >= 0.6) return Presence.Present;
        if (fraction <= 0.05) return Presence.Absent;
        return Presence.Partial;
    }

    /// <summary>
    /// The order of captures, so "hidden" can never come from a strip that was slow to appear: with exclusion on, a control capture (sharing allowed) must
    /// show the strip, then the test is captured, and an empty test is captured once more before the strip counts as hidden.
    /// </summary>
    public static Step NextStep(bool excluded, Presence? control, IReadOnlyList<Presence> tests)
    {
        if (!excluded)
        {
            if (tests.Count == 0) return new(StepKind.CaptureTest);
            return new(StepKind.Done, tests[0] == Presence.Absent ? new Outcome(OutcomeKind.Inconclusive) : new Outcome(OutcomeKind.Visible, false));
        }
        if (control is not { } c) return new(StepKind.CaptureControl);
        if (c != Presence.Present) return new(StepKind.Done, new Outcome(OutcomeKind.Inconclusive));
        if (tests.Any(t => t != Presence.Absent)) return new(StepKind.Done, new Outcome(OutcomeKind.Visible, true));
        return tests.Count >= 2 ? new(StepKind.Done, new Outcome(OutcomeKind.Hidden)) : new(StepKind.CaptureTest);
    }

    /// <summary>The strip: centred in the panel, up to 60 pixels tall, inset up to 16 at each side. Always inside the panel.</summary>
    public static Frame StripFrame(Frame panel)
    {
        var margin = Math.Min(16, panel.Width / 4);
        var width = Math.Max(1, panel.Width - 2 * margin);
        var height = Math.Max(1, Math.Min(60, panel.Height / 3));
        return new Frame(panel.MidX - width / 2, panel.Y + panel.Height / 2 - height / 2, width, height);
    }

    /// <summary>The strip in a captured image of the given screen (both top-left origin), scaled and rounded outward, clipped to the image; null when off it.</summary>
    public static (int X, int Y, int W, int H)? PixelRect(Frame strip, Frame screen, int imageWidth, int imageHeight)
    {
        if (screen.Width <= 0 || screen.Height <= 0 || imageWidth <= 0 || imageHeight <= 0) return null;
        double sx = imageWidth / screen.Width, sy = imageHeight / screen.Height;
        var x0 = Math.Floor((strip.X - screen.X) * sx); var x1 = Math.Ceiling((strip.Right - screen.X) * sx);
        var y0 = Math.Floor((strip.Y - screen.Y) * sy); var y1 = Math.Ceiling((strip.Bottom - screen.Y) * sy);
        var r = new Frame(x0, y0, x1 - x0, y1 - y0).Intersection(new Frame(0, 0, imageWidth, imageHeight));
        return r is { } c ? ((int)c.X, (int)c.Y, (int)c.Width, (int)c.Height) : null;
    }
}
