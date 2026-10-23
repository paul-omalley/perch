using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// Always On Top: the settings (the Mac's global/windowTools, in the same shape so they sync) and the pure rules for it. A port of the contract in
// docs/workspaces.md. No system calls here, so all of it is tested anywhere; the Windows app does the SetWindowPos calls and the border overlay.

/// <summary>Forgiving JSON reading, one key at a time, as the Mac's decoders are: a key of the wrong type takes its default and the rest are kept.</summary>
internal static class TolerantJson
{
    public static bool Bool(JsonElement e, bool fallback) => e.ValueKind switch { JsonValueKind.True => true, JsonValueKind.False => false, _ => fallback };
    public static double Number(JsonElement e, double fallback) => e.ValueKind == JsonValueKind.Number && e.TryGetDouble(out var d) && !double.IsNaN(d) && !double.IsInfinity(d) ? d : fallback;
    public static string? Text(JsonElement e) => e.ValueKind == JsonValueKind.String ? e.GetString() : null;

    public static int? WholeNumber(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Number || !e.TryGetDouble(out var d) || d != Math.Round(d) || Math.Abs(d) > int.MaxValue) return null;
        return (int)d;
    }

    public static List<string> Strings(JsonElement e, List<string> fallback)
    {
        if (e.ValueKind != JsonValueKind.Array) return fallback;
        var list = new List<string>();
        foreach (var item in e.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) return fallback;
            list.Add(item.GetString() ?? "");
        }
        return list;
    }

    public static void WriteExtra(Utf8JsonWriter w, Dictionary<string, JsonElement>? extra)
    {
        if (extra == null) return;
        foreach (var (name, value) in extra) { w.WritePropertyName(name); value.WriteTo(w); }
    }

    public static Dictionary<string, JsonElement>? CloneExtra(Dictionary<string, JsonElement>? extra) =>
        extra == null ? null : new Dictionary<string, JsonElement>(extra);

    /// <summary>The value written without any spacing, so the same value read from an indented file and from a compact one compares equal.</summary>
    private static string Compact(JsonElement e) => JsonSerializer.Serialize(e);

    public static bool SameExtra(Dictionary<string, JsonElement>? a, Dictionary<string, JsonElement>? b)
    {
        var ac = a?.Count ?? 0; var bc = b?.Count ?? 0;
        if (ac != bc) return false;
        if (ac == 0) return true;
        return a!.All(kv => b!.TryGetValue(kv.Key, out var o) && Compact(kv.Value) == Compact(o));
    }
}

/// <summary>The Always On Top settings: the Mac's <c>global/windowTools</c>. Defaults are off (no shortcut); nothing is pinned at start.</summary>
[JsonConverter(typeof(WindowToolsSettingsConverter))]
public sealed class WindowToolsSettings : IEquatable<WindowToolsSettings>
{
    public const double MinOpacity = 0.3;

    /// <summary>A macOS virtual key code (the config is shared with the Mac); <see cref="MacKeyMap"/> turns it into a Windows key. Null means no shortcut.</summary>
    public int? AlwaysOnTopKeyCode { get; set; }
    /// <summary>Any of control, option, command and shift (option is Alt, command is the Windows key).</summary>
    public List<string> AlwaysOnTopModifiers { get; set; } = new();
    /// <summary>A thin coloured border drawn around each pinned window.</summary>
    public bool PinBorder { get; set; } = true;
    public RGBA PinBorderColor { get; set; } = DefaultBorderColor();
    /// <summary>How see-through a pinned window is, from 0.3 to 1 (1 is solid).</summary>
    public double PinOpacity { get; set; } = 1;
    /// <summary>Clicks go through a pinned window to what is under it.</summary>
    public bool PinClickThrough { get; set; }
    /// <summary>Mac only: hide the floating copy while the real window is in front. Kept so it survives a save.</summary>
    public bool PinHideWhenFront { get; set; } = true;
    /// <summary>Mac only: send clicks on the floating copy to the real window. Kept so it survives a save.</summary>
    public bool PinSendClicks { get; set; }

    /// <summary>Fields this version does not know about, kept so a save does not lose them.</summary>
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public static RGBA DefaultBorderColor() => new(0.20, 0.55, 1.0, 1.0);

    public WindowToolsSettings Clone()
    {
        var c = (WindowToolsSettings)MemberwiseClone();
        c.AlwaysOnTopModifiers = new List<string>(AlwaysOnTopModifiers);
        c.PinBorderColor = PinBorderColor.Clone();
        c.Extra = TolerantJson.CloneExtra(Extra);
        return c;
    }

    /// <summary>The same settings held to their limits.</summary>
    public WindowToolsSettings Clamped()
    {
        var s = Clone();
        s.PinOpacity = Math.Min(Math.Max(PinOpacity, MinOpacity), 1);
        return s;
    }

    /// <summary>Whether a pinned window needs its look changed at all (see-through or click-through); otherwise it is only raised.</summary>
    public bool ChangesWindowLook => PinOpacity < 0.999 || PinClickThrough;

    public bool Equals(WindowToolsSettings? o) =>
        o != null && AlwaysOnTopKeyCode == o.AlwaysOnTopKeyCode && AlwaysOnTopModifiers.SequenceEqual(o.AlwaysOnTopModifiers)
        && PinBorder == o.PinBorder && SameColour(PinBorderColor, o.PinBorderColor) && PinOpacity == o.PinOpacity
        && PinClickThrough == o.PinClickThrough && PinHideWhenFront == o.PinHideWhenFront && PinSendClicks == o.PinSendClicks
        && TolerantJson.SameExtra(Extra, o.Extra);

    private static bool SameColour(RGBA a, RGBA b) => a.R == b.R && a.G == b.G && a.B == b.B && a.A == b.A;
    public override bool Equals(object? obj) => Equals(obj as WindowToolsSettings);
    public override int GetHashCode() => HashCode.Combine(AlwaysOnTopKeyCode, PinBorder, PinOpacity, PinClickThrough);
}

internal sealed class WindowToolsSettingsConverter : JsonConverter<WindowToolsSettings>
{
    private static RGBA? Colour(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        var c = new RGBA(0, 0, 0, 1);
        foreach (var p in e.EnumerateObject())
        {
            switch (p.Name)
            {
                case "r": c.R = TolerantJson.Number(p.Value, c.R); break;
                case "g": c.G = TolerantJson.Number(p.Value, c.G); break;
                case "b": c.B = TolerantJson.Number(p.Value, c.B); break;
                case "a": c.A = TolerantJson.Number(p.Value, c.A); break;
                default: (c.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = p.Value.Clone(); break;
            }
        }
        return c;
    }

    public override WindowToolsSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var s = new WindowToolsSettings();
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        var d = new WindowToolsSettings();
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "alwaysOnTopKeyCode": s.AlwaysOnTopKeyCode = TolerantJson.WholeNumber(v); break;
                case "alwaysOnTopModifiers": s.AlwaysOnTopModifiers = TolerantJson.Strings(v, d.AlwaysOnTopModifiers); break;
                case "pinBorder": s.PinBorder = TolerantJson.Bool(v, d.PinBorder); break;
                case "pinBorderColor": s.PinBorderColor = Colour(v) ?? WindowToolsSettings.DefaultBorderColor(); break;
                case "pinOpacity": s.PinOpacity = TolerantJson.Number(v, d.PinOpacity); break;
                case "pinClickThrough": s.PinClickThrough = TolerantJson.Bool(v, d.PinClickThrough); break;
                case "pinHideWhenFront": s.PinHideWhenFront = TolerantJson.Bool(v, d.PinHideWhenFront); break;
                case "pinSendClicks": s.PinSendClicks = TolerantJson.Bool(v, d.PinSendClicks); break;
                default: (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = v.Clone(); break;
            }
        }
        return s;
    }

    public override void Write(Utf8JsonWriter w, WindowToolsSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        if (s.AlwaysOnTopKeyCode is { } code) w.WriteNumber("alwaysOnTopKeyCode", code);      // absent when there is none, as the Mac writes it
        w.WriteStartArray("alwaysOnTopModifiers");
        foreach (var m in s.AlwaysOnTopModifiers) w.WriteStringValue(m);
        w.WriteEndArray();
        w.WriteBoolean("pinBorder", s.PinBorder);
        w.WriteStartObject("pinBorderColor");
        w.WriteNumber("r", s.PinBorderColor.R); w.WriteNumber("g", s.PinBorderColor.G); w.WriteNumber("b", s.PinBorderColor.B); w.WriteNumber("a", s.PinBorderColor.A);
        TolerantJson.WriteExtra(w, s.PinBorderColor.Extra);
        w.WriteEndObject();
        w.WriteNumber("pinOpacity", s.PinOpacity);
        w.WriteBoolean("pinClickThrough", s.PinClickThrough);
        w.WriteBoolean("pinHideWhenFront", s.PinHideWhenFront);
        w.WriteBoolean("pinSendClicks", s.PinSendClicks);
        TolerantJson.WriteExtra(w, s.Extra);
        w.WriteEndObject();
    }
}

/// <summary>What the pin rules need to know about a window. The Windows app fills it in from the system; the tests build it by hand.</summary>
public sealed record WindowFacts(
    long Handle, string Title, string ClassName, string? ExePath, int ProcessId,
    bool IsVisible = true, bool IsMinimised = false, bool IsCloaked = false, bool IsToolWindow = false, bool IsAppWindow = false,
    bool HasOwner = false, bool IsTopmost = false, int Width = 800, int Height = 600, bool IsOwnProcess = false)
{
    /// <summary>The program's file name without its folder or ".exe" ("msedge"), or null when it is not known.</summary>
    public string? ExeName => string.IsNullOrWhiteSpace(ExePath) ? null : Path.GetFileNameWithoutExtension(ExePath.Replace('\\', '/'));
}

public sealed record PinDecision(bool Ok, string? Reason = null)
{
    public static readonly PinDecision Allowed = new(true);
    public static PinDecision Refuse(string reason) => new(false, reason);
}

/// <summary>Which windows can be pinned.</summary>
public static class PinRules
{
    /// <summary>The desktop, the taskbar and the shell's own surfaces (never pinned).</summary>
    public static readonly string[] ShellClasses =
    {
        "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland",
        "XamlExplorerHostIslandWindow", "Windows.UI.Core.CoreWindow", "SHELLDLL_DefView",
    };

    public static bool IsShell(string className) => ShellClasses.Contains(className, StringComparer.OrdinalIgnoreCase);

    /// <summary>What the window is called in a message: its title, else its program, else "That window".</summary>
    public static string Label(WindowFacts w)
    {
        var title = w.Title.Trim();
        if (title.Length > 0) return title.Length <= 40 ? title : title[..39] + "…";
        return w.ExeName ?? "That window";
    }

    /// <summary>Whether the window may be pinned now, and if not, why in words. <paramref name="alreadyPinned"/> is whether Perch has pinned it (a pinned window is topmost because of Perch).</summary>
    public static PinDecision Check(WindowFacts w, bool alreadyPinned = false)
    {
        if (w.IsOwnProcess) return PinDecision.Refuse("Perch's own windows are never pinned.");
        if (IsShell(w.ClassName)) return PinDecision.Refuse("The desktop and the taskbar cannot be pinned.");
        if (alreadyPinned) return PinDecision.Allowed;
        if (!w.IsVisible || w.IsCloaked) return PinDecision.Refuse("That window is not showing.");
        if (w.IsMinimised) return PinDecision.Refuse($"{Label(w)} is minimised. Open it first.");
        if (w.IsTopmost) return PinDecision.Refuse($"{Label(w)} already stays on top by itself.");
        if (w.Width < 2 || w.Height < 2) return PinDecision.Refuse("That window has no size to pin.");
        return PinDecision.Allowed;
    }

    /// <summary>
    /// The window a pin or unpin should act on: the one in front, but when that is Perch (a switch on Home, a button on the page) or the shell (the tray
    /// menu), the last ordinary window that was in front. Null when there has been none.
    /// </summary>
    public static WindowFacts? ChooseFront(WindowFacts? foreground, WindowFacts? lastOrdinary)
    {
        if (foreground != null && !foreground.IsOwnProcess && !IsShell(foreground.ClassName)) return foreground;
        return lastOrdinary;
    }
}

public enum PinStepKind { NoWindow, Pin, Unpin, Refused }

public sealed record PinStep(PinStepKind Kind, WindowFacts? Window = null, string? Reason = null);

/// <summary>The windows Perch has pinned. Pure: the service tells it what happened and it answers what to do next.</summary>
public sealed class PinTracker
{
    private readonly List<(long Handle, string Label)> pinned = new();

    public int Count => pinned.Count;
    public bool Any => pinned.Count > 0;
    public bool IsPinned(long handle) => pinned.Any(p => p.Handle == handle);
    public IReadOnlyList<long> Handles => pinned.Select(p => p.Handle).ToList();
    public IReadOnlyList<(long Handle, string Label)> Entries => pinned.ToList();

    public void Add(long handle, string label)
    {
        pinned.RemoveAll(p => p.Handle == handle);
        pinned.Add((handle, label));
    }

    public bool Remove(long handle) => pinned.RemoveAll(p => p.Handle == handle) > 0;

    public List<long> Clear()
    {
        var all = pinned.Select(p => p.Handle).ToList();
        pinned.Clear();
        return all;
    }

    /// <summary>Forget windows that have closed (or that no longer stay on top by themselves being pinned). Returns the handles forgotten.</summary>
    public List<long> Forget(Func<long, bool> stillPinnable)
    {
        var gone = pinned.Where(p => !stillPinnable(p.Handle)).Select(p => p.Handle).ToList();
        pinned.RemoveAll(p => gone.Contains(p.Handle));
        return gone;
    }

    /// <summary>"1 window", "2 windows", or null when nothing is pinned (the automation state's detail).</summary>
    public string? Detail => pinned.Count == 0 ? null : pinned.Count == 1 ? "1 window" : $"{pinned.Count} windows";

    /// <summary>What a press of the shortcut (or a toggle) does for the window in front: pin it, unpin it, or say why not.</summary>
    public PinStep PlanToggle(WindowFacts? front)
    {
        if (front == null) return new PinStep(PinStepKind.NoWindow, null, "There is no window to pin.");
        if (IsPinned(front.Handle)) return new PinStep(PinStepKind.Unpin, front);
        var decision = PinRules.Check(front);
        return decision.Ok ? new PinStep(PinStepKind.Pin, front) : new PinStep(PinStepKind.Refused, front, decision.Reason);
    }

    /// <summary>What turning it "on" does: pin the front window (nothing to do when that window is already pinned).</summary>
    public PinStep PlanOn(WindowFacts? front)
    {
        if (front == null) return new PinStep(PinStepKind.NoWindow, null, "There is no window to pin.");
        if (IsPinned(front.Handle)) return new PinStep(PinStepKind.Refused, front, $"{PinRules.Label(front)} is already pinned.");
        return PlanToggle(front);
    }
}

/// <summary>Where the border goes and how thick it is.</summary>
public static class PinBorderGeometry
{
    public const double BaseThickness = 3;

    /// <summary>The border thickness in physical pixels for a display scale (1.5 for 150%): at least 2.</summary>
    public static int ThicknessPx(double scale) => (int)Math.Max(2, Math.Round(BaseThickness * Math.Max(scale, 0.5), MidpointRounding.AwayFromZero));

    /// <summary>The overlay's frame: the window's visible frame grown by the thickness all round, so the ring sits just outside it.</summary>
    public static RectD Overlay(RectD windowFrame, int thickness) =>
        new(windowFrame.X - thickness, windowFrame.Y - thickness, windowFrame.Width + 2 * thickness, windowFrame.Height + 2 * thickness);
}
