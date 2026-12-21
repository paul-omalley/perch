using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using Perch.Core.Config;
using Perch.Devices;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Windows.Engine;
using Perch.Windows.Shell;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The devices area bound to the app (contract section 15): devices as the shell lists them (every feature's), bindings read and written through the same engine call the Buttons page uses
/// (<c>UpdateConfig</c>: one config change, so the file, sync, the revision and the events follow), rename and forget through the Other mice page's own services (forget keeps its Undo), and keymaps from the
/// keyboards feature. The module itself (<see cref="DevicesModule"/>) is pure and lives in <c>Perch.Pointer.Core</c>; this is its host. Mirrors <c>DevicesHostModule.swift</c> on the Mac.
/// </summary>
internal sealed class DevicesHostPart : IDevicesHost
{
    private readonly PerchEngine engine;
    private int apiEdits;                       // edits the API is making itself: it publishes their binding.changed and device.changed, so the observers skip them
    private readonly object watchGate = new();
    private BindingSnapshot lastBindings = new();
    private Dictionary<string, string> lastConnected = new(), lastNames = new();
    private readonly Dictionary<string, BindingPorts.Change> pending = new();
    private System.Threading.Timer? flush;
    private V2Services? services;

    private static readonly HashSet<string> BuiltIn = new() { DeviceKinds.IstPro, DeviceKinds.Huge, DeviceKinds.MxMaster3S, DeviceKinds.MxMaster4, "spotlight1", DeviceKinds.Spotlight2, DeviceKinds.ProX2Superstrike, "trackpad" };

    public DevicesHostPart(PerchEngine engine) { this.engine = engine; }

    // ---- the UI thread

    private static T OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher ?? throw new Failure(ErrorCode.NotRunning, "Perch is still starting.", null, "Try again in a moment.").Throw();
        if (dispatcher.CheckAccess()) return work();
        var op = dispatcher.InvokeAsync(work);
        try
        {
            if (!op.Task.Wait(TimeSpan.FromSeconds(10))) throw new Failure(ErrorCode.Busy, "Perch's main thread did not answer in time.", null, "Try again in a moment.").Throw();
            return op.Task.Result;
        }
        catch (AggregateException e) when (e.InnerException != null)
        {
            System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(e.InnerException).Throw();
            throw;
        }
    }

    private DevicesFeature? Registry => FeatureHost.Current?.Features.OfType<DevicesFeature>().FirstOrDefault();

    // ---- devices

    private static string MakerOf(string kind, string? registered) =>
        !string.IsNullOrEmpty(registered) ? registered : kind is DeviceKinds.IstPro or DeviceKinds.Huge ? "ELECOM"
        : kind is DeviceKinds.MxMaster3S or DeviceKinds.MxMaster4 or "spotlight1" or DeviceKinds.Spotlight2 or DeviceKinds.ProX2Superstrike || kind.StartsWith("logi-", StringComparison.Ordinal) ? "Logitech" : "";

    private static IEnumerable<string> PagesOf(string family) => family switch
    {
        "keyboard" => new[] { "keys", "health" },
        "trackpad" => new[] { "buttons", "device" },
        _ => new[] { "buttons", "pointer", "effects", "device" },
    };

    public IReadOnlyList<DeviceFact> Devices()
    {
        var config = engine.Config;
        var features = FeatureHost.Current;
        var known = (Registry?.KnownMice() ?? Array.Empty<DevicesFeature.KnownMouse>()).ToDictionary(k => k.Kind);
        var settingsKinds = new HashSet<string>(PointerConfig.DeviceSettingsKinds(config));
        var list = new List<DeviceFact>();
        var seen = new HashSet<string>();
        foreach (var info in features?.AllDevices() ?? Array.Empty<DeviceInfo>())
        {
            if (!seen.Add(info.Kind)) continue;
            known.TryGetValue(info.Kind, out var k);
            var family = info.Class == DeviceClass.Keyboard ? "keyboard" : info.Kind == "trackpad" ? "trackpad" : (info.Kind is DeviceKinds.IstPro or DeviceKinds.Huge || k?.IsTrackball == true || info.PointerKind != null) ? "trackball" : "mouse";
            var facts = DeviceSubtitle.Parse(info.Subtitle);
            var builtIn = BuiltIn.Contains(info.Kind);
            var editable = k != null && !builtIn && family is "mouse" or "trackball";
            list.Add(new DeviceFact
            {
                Id = info.Kind, Name = info.Title, Maker = MakerOf(info.Kind, k?.Maker), Family = family, Connected = info.Tone == StatusTone.Good || info.Status == "Connected",
                Transport = info.Kind == "trackpad" ? "built-in" : facts.Transport ?? (k != null ? "usb" : null), Registered = true, BuiltIn = builtIn, Renamable = editable, Forgettable = editable && info.PointerKind == null,
                VendorId = k?.VendorId, ProductId = k?.ProductId, BatteryPercent = facts.Battery, Charging = facts.Battery == null ? null : facts.Charging, Firmware = facts.Firmware,
                Pages = PagesOf(family).ToList(),
                Controls = family == "keyboard" ? new List<ControlFact>() : ControlCatalog.For(info.Kind).Select(c => new ControlFact(c.Trigger.Kind, c.Trigger.Value, c.Title)).ToList(),
                HasOwnSettings = settingsKinds.Contains(info.Kind) || PointerConfig.HasOwnSettings(config, info.Kind),
                Notes = info.PointerKind != null ? new List<string> { "This keyboard has a trackball of its own: it is set up with the keyboard." } : new List<string>(),
            });
        }
        // A device the config has settings or bindings for that no feature lists now (unplugged and not registered): shown, so what is bound to it can be read.
        var names = new HashSet<string>(settingsKinds);
        foreach (var p in config.Profiles) if (p.Device != null) names.Add(p.Device);
        foreach (var kind in names.Where(n => seen.Add(n)))
            list.Add(new DeviceFact
            {
                Id = kind, Name = DeviceKinds.Title(kind), Maker = MakerOf(kind, null), Family = kind.StartsWith("kbd-", StringComparison.Ordinal) ? "keyboard" : "mouse", Connected = false, Registered = false,
                BuiltIn = BuiltIn.Contains(kind), Pages = new List<string>(), Controls = ControlCatalog.For(kind).Select(c => new ControlFact(c.Trigger.Kind, c.Trigger.Value, c.Title)).ToList(),
                HasOwnSettings = settingsKinds.Contains(kind) || PointerConfig.HasOwnSettings(config, kind), Notes = new List<string> { "Perch has settings or bindings for this device but has not seen it on this computer." },
            });
        return list;
    }

    // ---- bindings

    private static JsonNode? Node<T>(T value) => JsonSerializer.SerializeToNode(value, ConfigJson.Options);

    private static BindingSnapshot Snapshot(AppConfig c) =>
        new(c.Bindings.Select(b => Node(b)!), c.Profiles.Select(p => Node(p)!));

    public BindingSnapshot Bindings() => Snapshot(engine.Config);

    public IReadOnlyList<(string Id, string Name)> Macros()
    {
        try { return Perch.Macros.Core.MacroStore.Read(engine.Config).Select(m => (m.Id, m.Name)).ToList(); }
        catch (Exception) { return Array.Empty<(string, string)>(); }
    }

    public BindingEdit EditBindings(string source, bool apply, Func<BindingSnapshot, BindingEdit> body) => OnUi(() =>
    {
        var config = engine.Config;
        var edit = body(Snapshot(config));
        if (!apply || !edit.Writes) return edit;
        var before = (Bindings: config.Bindings.Select(b => ConfigJson.Deserialize<ButtonBinding>(ConfigJson.Serialize(b))!).ToList(), Profiles: config.Profiles.Select(p => ConfigJson.Deserialize<BindingProfile>(ConfigJson.Serialize(p))!).ToList());
        var updated = UndoableEdit.Copy(config);
        if (edit.NewBase != null) updated.Bindings = edit.NewBase.Select(n => n.Deserialize<ButtonBinding>(ConfigJson.Options)!).ToList();
        if (edit.NewProfiles != null) updated.Profiles = edit.NewProfiles.Select(n => n.Deserialize<BindingProfile>(ConfigJson.Options)!).ToList();
        Interlocked.Increment(ref apiEdits);
        try { engine.UpdateConfig(updated); }
        finally { Interlocked.Decrement(ref apiEdits); }
        lock (watchGate) lastBindings = Snapshot(engine.Config);
        if (edit.UndoMessage != null)
            UndoableEdit.Offer(engine, edit.UndoMessage, back => { back.Bindings = before.Bindings; back.Profiles = before.Profiles; });
        return edit;
    });

    // ---- rename and forget

    public void RenameDevice(string id, string name, string source, bool apply)
    {
        var d = Devices().FirstOrDefault(x => x.Id == id) ?? throw Failure.NotFound("device", id).Throw();
        if (!d.Renamable) throw Failure.Unsupported("deviceRename", "windows", "Only a mouse you set up yourself can be renamed.").Throw();
        if (!apply) return;
        Interlocked.Increment(ref apiEdits);
        try { if (Registry?.RenameKnown(id, name) != true) throw Failure.Unsupported("deviceRename", "windows", "Only a mouse you set up yourself can be renamed.").Throw(); }
        finally { Interlocked.Decrement(ref apiEdits); }
        lock (watchGate) lastNames = KnownNames();
    }

    public ForgetOutcome ForgetDevice(string id, string source, bool apply) => OnUi(() =>
    {
        var d = Devices().FirstOrDefault(x => x.Id == id) ?? throw Failure.NotFound("device", id).Throw();
        if (!d.Forgettable) throw Failure.Unsupported("deviceForget", "windows", "Only a mouse you set up yourself can be forgotten.").Throw();
        var config = engine.Config;
        var mine = config.Profiles.Where(p => p.Device == id).ToList();
        var outcome = new ForgetOutcome(d.Name, d.HasOwnSettings, mine.Sum(p => p.Bindings.Count), mine.Count(p => p.App != null));
        if (!apply) return outcome;
        Interlocked.Increment(ref apiEdits);
        try
        {
            var forgotten = Registry?.ForgetKnown(id);                                  // the registry, with its own Undo, exactly as the Other mice page does it
            var changed = UndoableEdit.Copy(config);
            var undo = ConfigEdits.ForgetDevice(id, changed);                           // and the settings, overrides and app profiles the config holds for it
            engine.UpdateConfig(changed);
            ToastCenter.OfferUndo($"Forgot {d.Name}", () =>
            {
                forgotten?.Undo();
                var back = UndoableEdit.Copy(engine.Config);
                undo.Restore(back);
                engine.UpdateConfig(back);
            });
        }
        finally { Interlocked.Decrement(ref apiEdits); }
        lock (watchGate) lastNames = KnownNames();
        return outcome;
    });

    // ---- shortcuts and actions

    public JsonObject? ParseShortcut(string text) => WinChord.Stored(text);
    public string? DescribeShortcut(JsonNode action) => WinChord.Describe(action);

    /// <summary>Why an action cannot run here (the planner the engine runs buttons with says so for a catalogue entry that is macOS only), or null.</summary>
    public string? ActionSupport(JsonNode action)
    {
        try { return Perch.Core.Actions.ActionPlanner.WhyNot(ConfigJson.Deserialize<ActionSpec>(action.ToJsonString())!); }
        catch (Exception) { return null; }
    }

    // ---- what applies now

    public ActiveContext ActiveContext()
    {
        var app = engine.CurrentApp;
        if (string.IsNullOrEmpty(app) || app == AppProfiles.Unknown) app = null;
        return new ActiveContext(app, app == null ? null : AppProfiles.NameOf(engine.Config, app), engine.RecentMouse, engine.IsPaused);
    }

    // ---- keymaps

    public KeymapResult Keymap(string board)
    {
        var source = KeyboardSync.Source;
        if (source == null) return KeymapResult.NotAvailable("Keyboards have not started on this PC.");
        if (!source.Connected().Contains(board))
            return Devices().Any(d => d.Id == board && d.Family == "keyboard") ? KeymapResult.NotAvailable("This keyboard is not connected, so its keymap has not been read.") : KeymapResult.Unknown;
        if (source.CurrentState(board) is not { } state || state.Layers <= 0) return KeymapResult.NotAvailable("The keymap has not been read from this keyboard yet.");
        var naming = new KeyboardDiffNaming();
        var per = Math.Max(1, state.Rows * state.Cols);
        var layers = new List<IReadOnlyList<IReadOnlyList<string?>>>();
        for (var l = 0; l < state.Layers; l++)
        {
            var rows = new List<IReadOnlyList<string?>>();
            for (var r = 0; r < state.Rows; r++)
            {
                var row = new List<string?>();
                for (var c = 0; c < state.Cols; c++)
                {
                    var i = l * per + r * state.Cols + c;
                    row.Add(i < state.Codes.Count ? QmkKeycode.Label(state.Codes[i], naming.CustomKeycodes, naming.Naming).Main : null);
                }
                rows.Add(row);
            }
            layers.Add(rows);
        }
        return KeymapResult.Of(new KeymapInfo(board, source.TitleOf(board), state.Layers, state.Rows, state.Cols, layers));
    }

    public string? KeymapSupport() => KeyboardSync.Source == null ? "Keyboards have not started on this PC." : null;

    // ---- apps

    public string? NormaliseApp(string text) => AppProfiles.IdFor(text);
    public string AppExample => "chrome.exe";

    // ---- events for what the app does itself

    /// <summary>
    /// Start watching: bindings changed in the Buttons page (or by sync or undo) raise <c>binding.changed</c>, and devices that come and go raise <c>device.connected</c> and <c>device.disconnected</c> (with the
    /// device's id and family); a mouse renamed, registered or forgotten in the app raises <c>device.changed</c>. What the API does itself is published by the module with its own source, so it is skipped here.
    /// </summary>
    public void Start(V2Services s)
    {
        services = s;
        lock (watchGate) { lastBindings = Snapshot(engine.Config); lastNames = KnownNames(); lastConnected = ConnectedNow(); }
        engine.ConfigChanged += OnConfigChanged;
        if (FeatureHost.Current is { } f) f.DevicesChanged += OnDevicesChanged;
    }

    private Dictionary<string, string> KnownNames() => (Registry?.KnownMice() ?? Array.Empty<DevicesFeature.KnownMouse>()).ToDictionary(k => k.Kind, k => k.Name);

    private Dictionary<string, string> ConnectedNow()
    {
        try { return Devices().Where(d => d.Connected).ToDictionary(d => d.Id, d => d.Name + "\n" + d.Family); }
        catch (Exception) { return new Dictionary<string, string>(); }
    }

    private void OnConfigChanged()
    {
        try
        {
            if (Volatile.Read(ref apiEdits) > 0 || services == null) return;
            var now = Snapshot(engine.Config);
            lock (watchGate)
            {
                var before = lastBindings; lastBindings = now;
                foreach (var c in BindingPorts.Diff(before, now))
                {
                    if (pending.TryGetValue(c.Id, out var was) && was.Action == "create" && c.Action is "update" or "move") continue;      // a create that is then edited stays a create; a delete wins
                    pending[c.Id] = c;
                }
                if (pending.Count > 0) flush ??= new System.Threading.Timer(_ => Flush(), null, 400, System.Threading.Timeout.Infinite);
            }
        }
        catch (Exception e) { Log.Warn("Automation: binding change watch failed: " + e.Message); }
    }

    private void Flush()
    {
        Dictionary<string, BindingPorts.Change> batch;
        lock (watchGate) { batch = new Dictionary<string, BindingPorts.Change>(pending); pending.Clear(); flush?.Dispose(); flush = null; }
        var s = services;
        if (s == null) return;
        foreach (var (id, c) in batch.OrderBy(b => b.Key, StringComparer.Ordinal))
            s.Events.Publish("binding.changed", new JsonObject { ["action"] = c.Action, ["id"] = id, ["device"] = c.Device, ["app"] = c.App, ["revision"] = s.Revision.Current, ["source"] = "ui" });
    }

    private void OnDevicesChanged()
    {
        try
        {
            var s = services;
            if (s == null) return;
            var connected = ConnectedNow();
            var names = KnownNames();
            List<(string Type, JsonObject Data)> events = new();
            lock (watchGate)
            {
                foreach (var (id, v) in connected.OrderBy(k => k.Key, StringComparer.Ordinal)) if (!lastConnected.ContainsKey(id)) events.Add(("device.connected", DeviceEvent(id, v)));
                foreach (var (id, v) in lastConnected.OrderBy(k => k.Key, StringComparer.Ordinal)) if (!connected.ContainsKey(id)) events.Add(("device.disconnected", DeviceEvent(id, v)));
                lastConnected = connected;
                if (Volatile.Read(ref apiEdits) == 0)
                {
                    foreach (var (id, name) in names.OrderBy(k => k.Key, StringComparer.Ordinal))
                    {
                        if (!lastNames.TryGetValue(id, out var was)) events.Add(("device.changed", Changed("register", id, name)));
                        else if (was != name) events.Add(("device.changed", Changed("rename", id, name)));
                    }
                    foreach (var (id, name) in lastNames.OrderBy(k => k.Key, StringComparer.Ordinal)) if (!names.ContainsKey(id)) events.Add(("device.changed", Changed("forget", id, name)));
                }
                lastNames = names;
            }
            foreach (var (type, data) in events) s.Events.Publish(type, data);
        }
        catch (Exception e) { Log.Warn("Automation: device change watch failed: " + e.Message); }
    }

    private static JsonObject DeviceEvent(string id, string nameAndFamily)
    {
        var parts = nameAndFamily.Split('\n');
        return new JsonObject { ["device"] = DeviceRecords.EventDevice(id, parts[0], parts.Length > 1 ? parts[1] : null) };
    }

    private JsonObject Changed(string action, string id, string name) => new()
    {
        ["action"] = action, ["device"] = DeviceRecords.EventDevice(id, name, DeviceRecords.FamilyOf(id)), ["revision"] = services!.Revision.Current, ["source"] = "ui",
    };
}
