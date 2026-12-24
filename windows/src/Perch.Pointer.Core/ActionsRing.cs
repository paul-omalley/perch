using System.Text.Json;
using Perch.Core.Catalog;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// Pure Actions Ring model ported from macOS ActionsRing.swift, adapted for Windows screen coordinates (y points down).
/// Slot 0 is straight up and slots run clockwise.
/// </summary>
public sealed class ActionsRingSpec
{
    public const int MaxSlots = 8;

    public List<ActionSpec> Slots { get; set; } = new();

    public ActionsRingSpec() { }

    public ActionsRingSpec(IEnumerable<ActionSpec> slots)
    {
        Slots = slots.Take(MaxSlots).ToList();
    }

    public static ActionsRingSpec OptionsPlusDefaults()
    {
        var ids = new[] { "cut", "copy", "paste", "navForward", "navBack", "undo", "redo", "openFinder" };
        var slots = ids.Select(id => ActionCatalog.Entry(id)?.Spec?.Clone() ?? new ActionSpec(ActionKinds.None)).ToList();
        return new ActionsRingSpec(slots);
    }

    public static string SummaryFor(int actions) => $"Actions Ring, {actions} action{(actions == 1 ? "" : "s")}";

    public string Summary => SummaryFor(Slots.Count(s => s.Kind != ActionKinds.None));

    public static bool AllowedInSlot(string kind) =>
        kind is not (ActionKinds.Gesture or ActionKinds.Press or ActionKinds.Passthrough or ActionKinds.Ring);

    public static bool CanOpenFrom(Trigger trigger) => trigger.Kind switch
    {
        Trigger.Wheel or "gesture" => false,
        Trigger.Control => trigger.Value != 0xF001 && trigger.Value != 0xF002,
        Trigger.HidBit or Trigger.Key => true,
        _ => true,
    };

    public static ActionSpec? OneShot(ActionSpec action)
    {
        if (action.Kind == ActionKinds.None || !AllowedInSlot(action.Kind)) return null;
        var a = action.Clone();
        if (a.Kind is ActionKinds.Effects or ActionKinds.PointerSpeed or ActionKinds.ScrollMode) a.Mode = "toggle";
        if (a.Kind == ActionKinds.System && a.SystemAction == "ringLens") a.SystemAction = "ringLensToggle";
        if (a.Kind == ActionKinds.System && a.SystemAction == "cheatSheet") a.SystemAction = "cheatSheetToggle";
        return a;
    }

    public static ActionsRingSpec From(ActionSpec action)
    {
        if (action.Ring is not { ValueKind: JsonValueKind.Object } el) return OptionsPlusDefaults();
        try
        {
            var decoded = el.Deserialize<ActionsRingSpec>(ConfigJson.Options);
            if (decoded == null) return OptionsPlusDefaults();
            if (!el.TryGetProperty("slots", out _)) return OptionsPlusDefaults();
            decoded.Slots = decoded.Slots.Take(MaxSlots).ToList();
            return decoded;
        }
        catch (JsonException) { return OptionsPlusDefaults(); }
    }

    public JsonElement ToJsonElement() =>
        ConfigJson.Deserialize<JsonElement>(ConfigJson.Serialize(new ActionsRingSpec(Slots)));
}

public sealed record ActionsRingGeometry(int SlotCount, double Radius = 110, double DeadZone = 28, double HysteresisDegrees = 6)
{
    public const double BubbleClearance = 40;
    private double Width => 360.0 / Math.Max(SlotCount, 1);

    /// <summary>Slot under pointer offset (Windows y-down coordinates). Slot 0 is straight up, clockwise.</summary>
    public int? Slot(double dx, double dy, int? previous)
    {
        if (SlotCount <= 0 || Math.Sqrt(dx * dx + dy * dy) < DeadZone) return null;
        var angle = Math.Atan2(dx, -dy) * 180.0 / Math.PI;
        if (angle < 0) angle += 360.0;
        if (previous is { } prev && prev >= 0 && prev < SlotCount)
        {
            var away = Math.Abs((angle - prev * Width + 540.0) % 360.0 - 180.0);
            if (away <= Width / 2.0 + HysteresisDegrees) return prev;
        }
        return (int)Math.Floor((angle + Width / 2.0) / Width) % SlotCount;
    }

    /// <summary>Bubble centre offset from the ring centre (Windows y-down coordinates).</summary>
    public PointD BubbleCentre(int slot)
    {
        var angle = slot * Width * Math.PI / 180.0;
        return new PointD(Radius * Math.Sin(angle), -Radius * Math.Cos(angle));
    }

    public PointD Centre(PointD press, RectD visible)
    {
        var offsets = Enumerable.Range(0, SlotCount).Select(BubbleCentre).ToArray();
        double ClampAxis(double value, double low, double high, IEnumerable<double> extent)
        {
            var list = extent.ToArray();
            if (list.Length == 0) return value;
            var lower = low - list.Min() + BubbleClearance;
            var upper = high - list.Max() - BubbleClearance;
            return lower > upper ? (low + high) / 2.0 : Math.Clamp(value, lower, upper);
        }
        return new PointD(
            ClampAxis(press.X, visible.X, visible.X + visible.Width, offsets.Select(o => o.X)),
            ClampAxis(press.Y, visible.Y, visible.Y + visible.Height, offsets.Select(o => o.Y)));
    }
}

public static class ActionsRingHaptics
{
    public const int HoverWaveform = 4;
    public const double MinimumGap = 0.03;

    public static bool TicksAllowed(bool deviceHasHaptics, bool? deviceReports, bool? setting) =>
        deviceHasHaptics && deviceReports != false && setting != false;
}

public abstract record ActionsRingEvent
{
    public sealed record Highlight(int? Slot) : ActionsRingEvent;
    public sealed record Tick(int Waveform) : ActionsRingEvent;
}

public abstract record ActionsRingOutcome
{
    public sealed record Run(int Slot, ActionSpec Action) : ActionsRingOutcome;
    public sealed record Cancelled() : ActionsRingOutcome;
}

public sealed class ActionsRingSession
{
    public ActionsRingSpec Spec { get; }
    public ActionsRingGeometry Geometry { get; }
    public double StartedAt { get; }
    public PointD Centre { get; }
    public PointD Origin { get; }
    public int? Highlighted { get; private set; }
    private readonly bool haptics;
    private double? lastTickAt;
    private bool interrupted;

    public ActionsRingSession(ActionsRingSpec spec, PointD press, RectD visible, double startedAt, bool haptics)
    {
        Spec = spec;
        Geometry = new ActionsRingGeometry(spec.Slots.Count);
        StartedAt = startedAt;
        this.haptics = haptics;
        Origin = press;
        Centre = Geometry.Centre(press, visible);
    }

    public List<ActionsRingEvent> Move(PointD point, double time)
    {
        var events = new List<ActionsRingEvent>();
        if (interrupted) return events;
        var now = Geometry.Slot(point.X - Origin.X, point.Y - Origin.Y, Highlighted);
        if (now == Highlighted) return events;
        Highlighted = now;
        events.Add(new ActionsRingEvent.Highlight(now));
        if (haptics && now != null && (lastTickAt == null || time - lastTickAt.Value >= ActionsRingHaptics.MinimumGap))
        {
            lastTickAt = time;
            events.Add(new ActionsRingEvent.Tick(ActionsRingHaptics.HoverWaveform));
        }
        return events;
    }

    public void Interrupt()
    {
        interrupted = true;
        Highlighted = null;
    }

    public ActionsRingOutcome Release()
    {
        if (interrupted || Highlighted is not { } slot || slot < 0 || slot >= Spec.Slots.Count || Spec.Slots[slot].Kind == ActionKinds.None)
            return new ActionsRingOutcome.Cancelled();
        return new ActionsRingOutcome.Run(slot, Spec.Slots[slot]);
    }
}

public sealed class ActionsRingHold
{
    public ActionsRingSession? Session { get; private set; }
    public Trigger? Owner { get; private set; }
    public string? Device { get; private set; }

    public bool IsOpen => Session != null;

    public bool Open(ActionsRingSession session, Trigger owner, string? device)
    {
        if (Session != null) return false;
        Session = session;
        Owner = owner;
        Device = device;
        return true;
    }

    public List<ActionsRingEvent> Move(PointD point, double time) =>
        Session?.Move(point, time) ?? new List<ActionsRingEvent>();

    public bool Interrupt(Trigger owner)
    {
        if (Session == null || !Equals(Owner, owner)) return false;
        Session.Interrupt();
        return true;
    }

    public ActionsRingOutcome? Release(Trigger owner)
    {
        if (Session == null || !Equals(Owner, owner)) return null;
        var outcome = Session.Release();
        Close();
        return outcome;
    }

    public bool Close()
    {
        if (Session == null) return false;
        Session = null;
        Owner = null;
        Device = null;
        return true;
    }
}
