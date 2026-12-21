namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Pure helpers for the Teleprompter "Test capture" probe.</summary>
public static class CaptureProbe
{
    public enum Presence { Present, Partial, Absent }

    public abstract record Outcome
    {
        public sealed record Visible(bool ExclusionWasOn) : Outcome;
        public sealed record Hidden : Outcome;
        public sealed record Inconclusive : Outcome;
    }

    public abstract record Step
    {
        public sealed record CaptureControl : Step;
        public sealed record CaptureTest : Step;
        public sealed record Done(Outcome Result) : Step;
    }

    public static bool IsMagenta(byte r, byte g, byte b) => r >= 200 && g <= 80 && b >= 200;

    public static Presence ClassifyPresence(int matching, int total)
    {
        if (total <= 0) return Presence.Absent;
        var fraction = (double)matching / total;
        if (fraction >= 0.6) return Presence.Present;
        if (fraction <= 0.05) return Presence.Absent;
        return Presence.Partial;
    }

    public static Step NextStep(bool excluded, Presence? control, IReadOnlyList<Presence> tests)
    {
        if (!excluded)
        {
            if (tests.Count == 0) return new Step.CaptureTest();
            return new Step.Done(tests[0] == Presence.Absent ? new Outcome.Inconclusive() : new Outcome.Visible(false));
        }
        if (control is not { } c) return new Step.CaptureControl();
        if (c != Presence.Present) return new Step.Done(new Outcome.Inconclusive());
        if (tests.Any(t => t != Presence.Absent)) return new Step.Done(new Outcome.Visible(true));
        return tests.Count >= 2 ? new Step.Done(new Outcome.Hidden()) : new Step.CaptureTest();
    }

    public static PrompterRect StripFrame(PrompterRect panel)
    {
        var margin = Math.Min(16.0, panel.Width / 4.0);
        var width = Math.Max(1.0, panel.Width - 2 * margin);
        var height = Math.Max(1.0, Math.Min(60.0, panel.Height / 3.0));
        return new PrompterRect(panel.MidX - width / 2.0, panel.MidY - height / 2.0, width, height);
    }

    /// <summary>Converts a strip rect in Windows top-left screen coordinates to cropped image pixel coordinates.</summary>
    public static PrompterRect PixelRect(PrompterRect strip, PrompterRect screen, int imageWidth, int imageHeight)
    {
        if (screen.Width <= 0 || screen.Height <= 0 || imageWidth <= 0 || imageHeight <= 0) return PrompterRect.Zero;
        var sx = imageWidth / screen.Width;
        var sy = imageHeight / screen.Height;
        var x0 = Math.Floor((strip.MinX - screen.MinX) * sx);
        var x1 = Math.Ceiling((strip.MaxX - screen.MinX) * sx);
        var y0 = Math.Floor((strip.MinY - screen.MinY) * sy);
        var y1 = Math.Ceiling((strip.MaxY - screen.MinY) * sy);
        var rect = new PrompterRect(x0, y0, x1 - x0, y1 - y0);
        return rect.Intersection(new PrompterRect(0, 0, imageWidth, imageHeight));
    }
}
