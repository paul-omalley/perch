using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// The plain values the windows area works with (contract section 9, "Displays and windows"). The host fills them from the operating system; the module does
// everything else with pure code, the same as the Mac's (Sources/RemapperCore/AutomationV2/Modules/Windows), so the two give the same JSON.

/// <summary>A rectangle in the desktop's global coordinates: y grows downwards from the top left of the main display. Physical pixels on Windows.</summary>
public readonly record struct WRect(double X, double Y, double W, double H)
{
    public double Area => Math.Max(0, W) * Math.Max(0, H);

    private static JsonNode R(double v) => JsonValue.Create(Math.Round(v * 100, MidpointRounding.AwayFromZero) / 100)!;

    /// <summary>Two decimals, so the same layout gives the same JSON on both platforms whatever the rounding of a division.</summary>
    public JsonObject ToJson() => new() { ["x"] = R(X), ["y"] = R(Y), ["w"] = R(W), ["h"] = R(H) };

    public double IntersectionArea(WRect o)
    {
        var ix = Math.Max(0, Math.Min(X + W, o.X + o.W) - Math.Max(X, o.X));
        var iy = Math.Max(0, Math.Min(Y + H, o.Y + o.H) - Math.Max(Y, o.Y));
        return ix * iy;
    }

    /// <summary><c>{x,y,w,h}</c> with numbers, or the text <c>x,y,w,h</c>. Null when it is neither.</summary>
    public static WRect? Parse(JsonNode? value)
    {
        if (value is not JsonValue and not JsonObject) return null;
        if (value is JsonValue v)
        {
            if (!v.TryGetValue<string>(out var s)) return null;
            var parts = s.Split(',').Select(p => double.TryParse(p.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? (double?)d : null).ToList();
            if (parts.Count != 4 || parts.Any(p => p == null)) return null;
            return new WRect(parts[0]!.Value, parts[1]!.Value, parts[2]!.Value, parts[3]!.Value);
        }
        var o = (JsonObject)value;
        double? Get(params string[] names) { foreach (var n in names) if (o[n] is JsonValue jv && jv.TryGetValue<double>(out var d)) return d; return null; }
        var x = Get("x"); var y = Get("y"); var w = Get("w", "width"); var h = Get("h", "height");
        return x == null || y == null || w == null || h == null ? null : new WRect(x.Value, y.Value, w.Value, h.Value);
    }
}

/// <summary>One display as the host reports it. The module numbers them (<c>Index</c>) and says which windows are on each.</summary>
public sealed record DisplayRecord(string Id, string Name, bool Main, WRect Frame, WRect Usable, double Scale, int PixelsWide, int PixelsHigh)
{
    public static DisplayRecord Make(string id, string name, bool main, WRect frame, WRect? usable = null, double scale = 1, int? pixelsWide = null, int? pixelsHigh = null) =>
        new(id, name, main, frame, usable ?? frame, scale, pixelsWide ?? (int)Math.Round(frame.W * scale, MidpointRounding.AwayFromZero), pixelsHigh ?? (int)Math.Round(frame.H * scale, MidpointRounding.AwayFromZero));
}

/// <summary>One window as the host reports it.</summary>
public sealed record WindowRecord
{
    /// <summary><c>w</c> and the HWND as a decimal (Windows) or the CGWindowID (Mac).</summary>
    public required string Id { get; init; }
    public required string AppName { get; init; }
    public string? BundleId { get; init; }
    public string? Exe { get; init; }
    public int Pid { get; init; }
    /// <summary>Empty when the platform will not say.</summary>
    public string Title { get; init; } = "";
    public required WRect Frame { get; init; }
    public bool Minimised { get; init; }
    public bool Fullscreen { get; init; }
    /// <summary>An ordinary, standard window of a regular app (what <c>window list</c> shows without <c>--all</c>).</summary>
    public bool Ordinary { get; init; } = true;
    public int Layer { get; init; }
    public bool CanMove { get; init; } = true;
    public bool CanResize { get; init; } = true;
    /// <summary>Windows only: an elevated window, which an unelevated Perch cannot move.</summary>
    public bool? Elevated { get; init; }

    /// <summary>The key that says two windows belong to one app: the bundle id or exe name, else the name.</summary>
    public string AppKey => BundleId ?? Exe ?? AppName;
}

public readonly record struct PinOutcome(bool Changed);

/// <summary>
/// What the windows area needs from the platform app: a narrow interface (contract section 15.1), registered with <c>HostBridge.Add</c> and read with
/// <c>Host.Service&lt;IWindowsAreaHost&gt;()</c>. Every method may be called from any thread; the implementation hops to the UI thread itself when it has to.
/// Methods that act on a window return the window as it is afterwards (read back, so a window the system clamped shows its real size) or throw an
/// <see cref="ApiFailure"/>.
/// </summary>
public interface IWindowsAreaHost
{
    /// <summary><c>liveCopy</c> (Mac) or <c>topmost</c> (Windows): how Always On Top is done.</summary>
    string PinMode { get; }
    /// <summary>Whether window titles are real.</summary>
    bool TitlesAvailable { get; }
    /// <summary>Whether Perch can move another elevated window. Null on a platform with no such rule.</summary>
    bool? ElevatedWindowMove { get; }

    IReadOnlyList<DisplayRecord> Displays();
    /// <summary>Front to back. With <paramref name="all"/> the helper, panel and other-layer windows are in it too.</summary>
    IReadOnlyList<WindowRecord> Windows(bool all);
    /// <summary>The window an action with no target would act on: the front app's front ordinary window (never one of Perch's own).</summary>
    string? FrontWindowId();
    IReadOnlyList<string> PinnedWindowIds();

    /// <summary>Do a named layout (<c>leftHalf</c>, <c>nextDisplay</c>, <c>restoreWindow</c>...) on this window, with the placement retry and the restore history.</summary>
    WindowRecord ApplyLayout(string layout, string windowId);
    WindowRecord Place(WRect frame, string windowId);
    WindowRecord Minimise(string windowId);
    WindowRecord Focus(string windowId);
    PinOutcome Pin(string windowId);
    PinOutcome Unpin(string windowId);
}
