using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// A fake desktop for the windows area, built from the host fixture's <c>windows</c> member (docs/conformance/hosts/windows.json). It moves windows with the same
/// pure layout code the app uses, so the conformance cases are deterministic and no real window is touched. A mirror of Tests/RemapperCoreTests/AutomationV2WindowsSupport.swift.
/// </summary>
internal sealed class FakeWindowsHost : IWindowsAreaHost
{
    public string PinMode { get; set; } = "liveCopy";
    public bool TitlesAvailable { get; set; } = true;
    public bool? ElevatedWindowMove { get; set; }
    public List<DisplayRecord> DisplayList { get; } = new();
    public List<WindowRecord> WindowList { get; } = new();
    public string? Front { get; set; }
    public List<string> Pinned { get; } = new();
    public Dictionary<string, WRect> Originals { get; } = new();
    public List<string> Calls { get; } = new();

    public FakeWindowsHost() { }

    public FakeWindowsHost(JsonObject fixture)
    {
        PinMode = fixture["pinMode"]?.GetValue<string>() ?? "liveCopy";
        TitlesAvailable = fixture["titlesAvailable"]?.GetValue<bool>() ?? true;
        ElevatedWindowMove = fixture["elevatedWindowMove"]?.GetValue<bool>();
        Front = fixture["front"]?.GetValue<string>();
        if (fixture["pinned"] is JsonArray pinned) Pinned.AddRange(pinned.Select(p => p!.GetValue<string>()));
        foreach (var d in fixture["displays"]?.AsArray() ?? new JsonArray())
        {
            var frame = WRect.Parse(d!["frame"]) ?? new WRect(0, 0, 1, 1);
            DisplayList.Add(DisplayRecord.Make(d["id"]?.GetValue<string>() ?? "", d["name"]?.GetValue<string>() ?? "", d["main"]?.GetValue<bool>() ?? false, frame, WRect.Parse(d["usable"]), d["scale"]?.GetValue<double>() ?? 1));
        }
        foreach (var w in fixture["windows"]?.AsArray() ?? new JsonArray())
        {
            var app = w!["app"] as JsonObject;
            WindowList.Add(new WindowRecord
            {
                Id = w["id"]?.GetValue<string>() ?? "", AppName = app?["name"]?.GetValue<string>() ?? "", BundleId = app?["bundleId"]?.GetValue<string>(), Exe = app?["exe"]?.GetValue<string>(),
                Pid = app?["pid"]?.GetValue<int>() ?? 0, Title = w["title"]?.GetValue<string>() ?? "", Frame = WRect.Parse(w["frame"]) ?? new WRect(0, 0, 100, 100),
                Minimised = w["minimised"]?.GetValue<bool>() ?? false, Fullscreen = w["fullscreen"]?.GetValue<bool>() ?? false, Ordinary = w["ordinary"]?.GetValue<bool>() ?? true,
                Layer = w["layer"]?.GetValue<int>() ?? 0, CanMove = w["canMove"]?.GetValue<bool>() ?? true, CanResize = w["canResize"]?.GetValue<bool>() ?? true, Elevated = w["elevated"]?.GetValue<bool>(),
            });
        }
    }

    /// <summary>The module list with the windows area bound to a fake desktop, when the fixture has one (otherwise the list is unchanged).</summary>
    public static List<IAutomationModule> Bind(IEnumerable<IAutomationModule> modules, JsonObject? fixture)
    {
        var list = modules.ToList();
        if (fixture?["windows"] is not JsonObject w) return list;
        var fake = new FakeWindowsHost(w);
        for (var i = 0; i < list.Count; i++) if (list[i] is WindowsModule) list[i] = new WindowsModule(fake);
        return list;
    }

    public IReadOnlyList<DisplayRecord> Displays() => DisplayList.ToList();
    public IReadOnlyList<WindowRecord> Windows(bool all) => (all ? WindowList : WindowList.Where(w => w.Ordinary)).ToList();
    public string? FrontWindowId() => Front;
    public IReadOnlyList<string> PinnedWindowIds() => Pinned.ToList();

    private int Index(string id) { var i = WindowList.FindIndex(w => w.Id == id); return i >= 0 ? i : throw Failure.NotFound("window", id).Throw(); }

    public WindowRecord ApplyLayout(string layout, string windowId)
    {
        Calls.Add($"layout:{layout}:{windowId}");
        var i = Index(windowId);
        var numbered = DisplayCatalog.Number(DisplayList);
        var w = WindowList[i];
        var on = DisplayCatalog.Holding(w.Frame, numbered) ?? throw new Failure(ErrorCode.Internal, "No display.").Throw();
        WRect target;
        if (layout == "restoreWindow")
        {
            if (!Originals.TryGetValue(windowId, out var original)) throw new Failure(ErrorCode.InvalidArgument, "No previous window size to restore.", new JsonObject { ["reason"] = "nothing-to-restore" }).Throw();
            target = original;
            Originals.Remove(windowId);
        }
        else if (layout is "nextDisplay" or "previousDisplay")
        {
            var at = numbered.FindIndex(n => n.Id == on.Id);
            if (numbered.Count < 2 || at < 0) throw new Failure(ErrorCode.InvalidArgument, "Only one display.", new JsonObject { ["reason"] = "one-display" }).Throw();
            var step = layout == "nextDisplay" ? 1 : -1;
            var other = numbered[(at + step + numbered.Count) % numbered.Count];
            Originals.TryAdd(windowId, w.Frame);
            target = LayoutMath.Moved(w.Frame, on.Record.Usable, other.Record.Usable);
        }
        else
        {
            var rect = LayoutMath.Target(layout, on.Record.Usable, w.Frame) ?? throw Failure.Invalid("Unknown layout.", "unknown-layout").Throw();
            Originals.TryAdd(windowId, w.Frame);
            target = rect;
        }
        WindowList[i] = w with { Frame = target };
        return WindowList[i];
    }

    public WindowRecord Place(WRect frame, string windowId)
    {
        Calls.Add("place:" + windowId);
        var i = Index(windowId);
        Originals.TryAdd(windowId, WindowList[i].Frame);
        WindowList[i] = WindowList[i] with { Frame = frame };
        return WindowList[i];
    }

    public WindowRecord Minimise(string windowId)
    {
        Calls.Add("minimise:" + windowId);
        var i = Index(windowId);
        WindowList[i] = WindowList[i] with { Minimised = true };
        return WindowList[i];
    }

    public WindowRecord Focus(string windowId)
    {
        Calls.Add("focus:" + windowId);
        var i = Index(windowId);
        var w = WindowList[i] with { Minimised = false };
        Front = windowId;
        // Front to back: the focused window goes first.
        WindowList.RemoveAt(i);
        WindowList.Insert(0, w);
        return w;
    }

    public PinOutcome Pin(string windowId)
    {
        Calls.Add("pin:" + windowId);
        Index(windowId);
        if (Pinned.Contains(windowId)) return new PinOutcome(false);
        Pinned.Add(windowId);
        return new PinOutcome(true);
    }

    public PinOutcome Unpin(string windowId)
    {
        Calls.Add("unpin:" + windowId);
        return Pinned.Remove(windowId) ? new PinOutcome(true) : new PinOutcome(false);
    }
}
