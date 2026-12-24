using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// Reads and writes the pointer feature's parts of the shared config file, in the Mac's shapes: the top-level sections
/// <c>effects</c>, <c>gate</c>, <c>pointerSpeed</c> and <c>scroll</c> (shared by every mouse), <c>deviceOverrides[kind]</c> (a mouse's
/// own copy of those), and the <c>scrollDirection</c>, <c>smoothScroll</c> and <c>reverse*Scroll</c> fields of <c>deviceSettings[kind]</c>.
/// Every write goes to a copy of the config (see the feature guide) and touches only the field it owns.
/// </summary>
public static class PointerConfig
{
    public const string EffectsSection = "effects", GateSection = "gate", PointerSpeedSection = "pointerSpeed", ScrollSection = "scroll",
        DeviceSettingsSection = "deviceSettings", DeviceOverridesSection = "deviceOverrides";

    internal static T Roundtrip<T>(T value) where T : class =>
        ConfigJson.Deserialize<T>(ConfigJson.Serialize(value)) ?? throw new InvalidDataException("Could not copy " + typeof(T).Name);

    /// <summary>A copy of the config that can be edited without touching the live one.</summary>
    public static AppConfig Copy(AppConfig config) => ConfigStore.Decode(ConfigStore.Encode(config));

    // ---- the settings in force for a mouse: its own, else the shared ones

    private static Dictionary<string, DeviceOverrides> Overrides(AppConfig c) =>
        c.GetSection<Dictionary<string, DeviceOverrides>>(DeviceOverridesSection) ?? new Dictionary<string, DeviceOverrides>();

    private static DeviceOverrides? OverridesFor(AppConfig c, string? device) =>
        device != null && Overrides(c).TryGetValue(device, out var o) ? o : null;

    public static EffectSettings SharedEffects(AppConfig c) => c.GetSection<EffectSettings>(EffectsSection) ?? new EffectSettings();
    public static PointerSpeedSettings SharedPointerSpeed(AppConfig c) => c.GetSection<PointerSpeedSettings>(PointerSpeedSection) ?? new PointerSpeedSettings();
    public static ScrollSettings SharedScroll(AppConfig c) => c.GetSection<ScrollSettings>(ScrollSection) ?? new ScrollSettings();
    public static GateConfig SharedGate(AppConfig c) => c.GetSection<GateConfig>(GateSection) ?? new GateConfig();

    public static EffectSettings Effects(AppConfig c, string? device) => OverridesFor(c, device)?.Effects ?? SharedEffects(c);
    public static PointerSpeedSettings PointerSpeed(AppConfig c, string? device) => OverridesFor(c, device)?.PointerSpeed ?? SharedPointerSpeed(c);
    public static ScrollSettings Scroll(AppConfig c, string? device) => OverridesFor(c, device)?.Scroll ?? SharedScroll(c);
    public static GateConfig Gate(AppConfig c, string? device) => OverridesFor(c, device)?.Gate ?? SharedGate(c);

    // ---- the cursor ring (one for the whole PC) and the wheel choices every mouse starts from

    public const string RingSection = "ring", SharedWheelSection = "sharedWheel";

    public static RingSettings Ring(AppConfig c) => c.GetSection<RingSettings>(RingSection) ?? new RingSettings();
    public static void UpdateRing(AppConfig c, Action<RingSettings> change) { var r = Ring(c); change(r); c.SetSection(RingSection, r); }

    public const string KeystrokesSection = "keystrokes";

    public static KeystrokeSettings Keystrokes(AppConfig c) => c.GetSection<KeystrokeSettings>(KeystrokesSection) ?? new KeystrokeSettings();
    public static void UpdateKeystrokes(AppConfig c, Action<KeystrokeSettings> change) { var k = Keystrokes(c); change(k); c.SetSection(KeystrokesSection, k); }

    public const string KeepAwakeSection = "keepAwake", DesktopSection = "desktop", MirrorSection = "mirror";

    public static KeepAwakeSettings KeepAwake(AppConfig c) => c.GetSection<KeepAwakeSettings>(KeepAwakeSection) ?? new KeepAwakeSettings();
    public static void UpdateKeepAwake(AppConfig c, Action<KeepAwakeSettings> change) { var k = KeepAwake(c); change(k); c.SetSection(KeepAwakeSection, k); }
    public static DesktopSettings Desktop(AppConfig c) => c.GetSection<DesktopSettings>(DesktopSection) ?? new DesktopSettings();
    public static void UpdateDesktop(AppConfig c, Action<DesktopSettings> change) { var d = Desktop(c); change(d); c.SetSection(DesktopSection, d); }
    public const string PointerToolsSection = "pointerTools";

    /// <summary>Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump (the Mac's global/pointerTools). All off by default.</summary>
    public static PointerToolsSettings PointerTools(AppConfig c) => c.GetSection<PointerToolsSettings>(PointerToolsSection) ?? new PointerToolsSettings();
    public static void UpdatePointerTools(AppConfig c, Action<PointerToolsSettings> change) { var p = PointerTools(c); change(p); c.SetSection(PointerToolsSection, p); }

    public const string WindowToolsSection = "windowTools";

    /// <summary>Always On Top (the Mac's global/windowTools): its shortcut, border, see-through and click-through settings. Nothing is pinned at start. (Workspaces are in <see cref="WorkspaceStore"/>.)</summary>
    public static WindowToolsSettings WindowTools(AppConfig c) => c.GetSection<WindowToolsSettings>(WindowToolsSection) ?? new WindowToolsSettings();
    public static void UpdateWindowTools(AppConfig c, Action<WindowToolsSettings> change) { var w = WindowTools(c); change(w); c.SetSection(WindowToolsSection, w); }

    public const string ZoomToolsSection = "zoomTools";

    /// <summary>Zoom, Draw and the break timer (the Mac's global/zoomTools): three hot keys and the pen, text and break settings. No hot keys to begin with.</summary>
    public static ZoomToolsSettings ZoomTools(AppConfig c) => c.GetSection<ZoomToolsSettings>(ZoomToolsSection) ?? new ZoomToolsSettings();
    public static void UpdateZoomTools(AppConfig c, Action<ZoomToolsSettings> change) { var z = ZoomTools(c); change(z); c.SetSection(ZoomToolsSection, z); }

    public const string HomeSection = "home";

    /// <summary>What Home shows (the Mac's global/home): the ordered quick action ids. The usual eight until the person changes them; a missing or odd section reads as the usual set.</summary>
    public static HomeSettings Home(AppConfig c) => c.GetSection<HomeSettings>(HomeSection) ?? new HomeSettings();
    public static void UpdateHome(AppConfig c, Action<HomeSettings> change) { var h = Home(c); change(h); c.SetSection(HomeSection, h); }

    public static MirrorSettings Mirror(AppConfig c) => c.GetSection<MirrorSettings>(MirrorSection) ?? new MirrorSettings();
    public static void UpdateMirror(AppConfig c, Action<MirrorSettings> change) { var m = Mirror(c); change(m); c.SetSection(MirrorSection, m); }

    public const string AudioSection = "audio";

    public static Audio.AudioSettings Audio(AppConfig c) => c.GetSection<Audio.AudioSettings>(AudioSection) ?? new Audio.AudioSettings();
    public static void UpdateAudio(AppConfig c, Action<Audio.AudioSettings> change) { var a = Audio(c); change(a); c.SetSection(AudioSection, a); }

    public const string HyperKeySection = "hyperKey";

    public static HyperKey.HyperKeySettings HyperKey(AppConfig c) => c.GetSection<HyperKey.HyperKeySettings>(HyperKeySection) ?? new HyperKey.HyperKeySettings();
    public static void UpdateHyperKey(AppConfig c, Action<HyperKey.HyperKeySettings> change) { var h = HyperKey(c); change(h); c.SetSection(HyperKeySection, h); }

    public const string TeleprompterSection = "teleprompter";

    public static Teleprompter.TeleprompterSettings Teleprompter(AppConfig c) => c.GetSection<Teleprompter.TeleprompterSettings>(TeleprompterSection) ?? new Teleprompter.TeleprompterSettings();
    public static void UpdateTeleprompter(AppConfig c, Action<Teleprompter.TeleprompterSettings> change) { var t = Teleprompter(c); change(t); c.SetSection(TeleprompterSection, t); }

    public const string ScenesSection = "scenes";

    public static List<PerchScene> Scenes(AppConfig c) => SceneStore.Read(c);
    public static void SetScenes(AppConfig c, IEnumerable<PerchScene> scenes) => SceneStore.Write(c, scenes);
    public static void UpdateScenes(AppConfig c, Action<List<PerchScene>> change) { var list = Scenes(c); change(list); SetScenes(c, list); }

    public const string TalkTimerSection = "talkTimer";

    public static TalkTimerSettings TalkTimer(AppConfig c) => c.GetSection<TalkTimerSettings>(TalkTimerSection) ?? new TalkTimerSettings();
    public static void SetTalkTimer(AppConfig c, TalkTimerSettings settings) => c.SetSection(TalkTimerSection, settings.Normalized());
    public static void UpdateTalkTimer(AppConfig c, Action<TalkTimerSettings> change) { var t = TalkTimer(c); change(t); SetTalkTimer(c, t); }

    public const string CheatSheetSection = "cheatSheet";

    public static CheatSheetSettings CheatSheet(AppConfig c) => c.GetSection<CheatSheetSettings>(CheatSheetSection) ?? new CheatSheetSettings();
    public static void SetCheatSheet(AppConfig c, CheatSheetSettings settings) => c.SetSection(CheatSheetSection, settings);

    public const string DeskKvmSection = "deskKvm";

    public static DeskKvmSettings DeskKvm(AppConfig c) => c.GetSection<DeskKvmSettings>(DeskKvmSection) ?? new DeskKvmSettings();
    public static void SetDeskKvm(AppConfig c, DeskKvmSettings settings) => c.SetSection(DeskKvmSection, settings);
    public static void UpdateDeskKvm(AppConfig c, Action<DeskKvmSettings> change) { var d = DeskKvm(c); change(d); SetDeskKvm(c, d); }

    public static SharedWheelSettings SharedWheel(AppConfig c) => c.GetSection<SharedWheelSettings>(SharedWheelSection) ?? new SharedWheelSettings();
    public static void UpdateSharedWheel(AppConfig c, Action<SharedWheelSettings> change)
    {
        var w = SharedWheel(c);
        change(w);
        if (w.IsEmpty) { if (c.Extra?.Remove(SharedWheelSection) == true && c.Extra.Count == 0) c.Extra = null; }
        else c.SetSection(SharedWheelSection, w);
    }

    /// <summary>Whether a mouse has effect settings of its own (not just a gate or scroll copy).</summary>
    public static bool HasOwnEffects(AppConfig c, string? device) => OverridesFor(c, device)?.Effects != null;

    public static bool HasOwnSettings(AppConfig c, string device) => !(OverridesFor(c, device)?.IsEmpty ?? true);

    private static void Edit(AppConfig c, string device, Action<DeviceOverrides> change)
    {
        var all = Overrides(c);
        if (!all.TryGetValue(device, out var o)) { o = new DeviceOverrides(); all[device] = o; }
        change(o);
        if (o.IsEmpty) all.Remove(device);
        c.SetSection(DeviceOverridesSection, all);
    }

    /// <summary>Change the effect settings for one mouse. The first change gives it its own copy of what it was using.</summary>
    public static void UpdateEffects(AppConfig c, string? device, Action<EffectSettings> change)
    {
        var shared = SharedEffects(c);
        if (device == null) { var copy = shared.Clone(); change(copy); c.SetSection(EffectsSection, copy); return; }
        Edit(c, device, o => { var v = o.Effects ?? shared.Clone(); change(v); o.Effects = v; });
    }

    public static void UpdatePointerSpeed(AppConfig c, string? device, Action<PointerSpeedSettings> change)
    {
        var shared = SharedPointerSpeed(c);
        if (device == null) { var copy = shared.Clone(); change(copy); c.SetSection(PointerSpeedSection, copy); return; }
        Edit(c, device, o => { var v = o.PointerSpeed ?? shared.Clone(); change(v); o.PointerSpeed = v; });
    }

    public static void UpdateScroll(AppConfig c, string? device, Action<ScrollSettings> change)
    {
        var shared = SharedScroll(c);
        if (device == null) { var copy = shared.Clone(); change(copy); c.SetSection(ScrollSection, copy); return; }
        Edit(c, device, o => { var v = o.Scroll ?? shared.Clone(); change(v); o.Scroll = v; });
    }

    public static void UpdateGate(AppConfig c, string? device, Action<GateConfig> change)
    {
        var shared = SharedGate(c);
        if (device == null) { var copy = shared.Clone(); change(copy); c.SetSection(GateSection, copy); return; }
        Edit(c, device, o => { var v = o.Gate ?? shared.Clone(); change(v); o.Gate = v; });
    }

    /// <summary>Back to the shared settings for one mouse.</summary>
    public static void ClearOwnSettings(AppConfig c, string device)
    {
        var all = Overrides(c);
        if (all.Remove(device)) c.SetSection(DeviceOverridesSection, all);
    }

    // ---- fields of deviceSettings[kind] this feature owns (the rest belong to other features and are never touched)

    private static JsonObject DeviceSettingsObject(AppConfig c)
    {
        if (c.Extra == null || !c.Extra.TryGetValue(DeviceSettingsSection, out var el) || el.ValueKind != JsonValueKind.Object) return new JsonObject();
        return JsonNode.Parse(el.GetRawText()) as JsonObject ?? new JsonObject();
    }

    private static JsonObject? DeviceObject(AppConfig c, string kind) => DeviceSettingsObject(c)[kind] as JsonObject;

    /// <summary>Every device kind that has an entry in <c>deviceSettings</c>.</summary>
    public static IReadOnlyList<string> DeviceSettingsKinds(AppConfig c) => DeviceSettingsObject(c).Select(p => p.Key).ToList();

    private static T? Read<T>(JsonObject? o, string name) where T : class
    {
        if (o == null || !o.TryGetPropertyValue(name, out var n) || n == null) return null;
        try { return n.Deserialize<T>(ConfigJson.Options); } catch (JsonException) { return null; }
    }

    private static bool? ReadBool(JsonObject? o, string name)
    {
        if (o == null || !o.TryGetPropertyValue(name, out var n) || n is not JsonValue v) return null;
        return v.TryGetValue<bool>(out var b) ? b : null;
    }

    private static void EditDevice(AppConfig c, string kind, Action<JsonObject> change)
    {
        var all = DeviceSettingsObject(c);
        var dev = all[kind] as JsonObject ?? new JsonObject();
        change(dev);
        if (dev.Count == 0) all.Remove(kind); else all[kind] = dev;
        c.SetSection(DeviceSettingsSection, all);
    }

    /// <summary>The wheel direction a mouse has chosen for itself, or null if it has made no choice (it then uses the shared one).</summary>
    public static ScrollDirectionPreference? OwnScrollDirection(AppConfig c, string kind)
    {
        var text = DeviceObject(c, kind)?["scrollDirection"] is JsonValue v && v.TryGetValue<string>(out var str) ? str : null;
        return text switch
        {
            "natural" => ScrollDirectionPreference.Natural,
            "traditional" => ScrollDirectionPreference.Traditional,
            "followSystem" => ScrollDirectionPreference.FollowSystem,
            _ => null,
        };
    }

    /// <summary>The wheel direction in force for a mouse: its own choice, else the shared one, else follow the system.</summary>
    public static ScrollDirectionPreference ScrollDirection(AppConfig c, string kind) =>
        OwnScrollDirection(c, kind) ?? SharedWheel(c).ScrollDirection ?? ScrollDirectionPreference.FollowSystem;

    public static bool ReverseVertical(AppConfig c, string kind) => ReadBool(DeviceObject(c, kind), "reverseVerticalScroll") == true;
    public static bool ReverseHorizontal(AppConfig c, string kind) => ReadBool(DeviceObject(c, kind), "reverseHorizontalScroll") == true;

    /// <summary>The smooth scrolling a mouse has set for itself, or null if it has made no choice.</summary>
    public static SmoothScrollSettings? OwnSmoothScroll(AppConfig c, string kind) => Read<SmoothScrollSettings>(DeviceObject(c, kind), "smoothScroll");

    /// <summary>Smooth scrolling in force for a mouse: its own settings, else the shared ones.</summary>
    public static SmoothScrollSettings? SmoothScroll(AppConfig c, string kind) => OwnSmoothScroll(c, kind) ?? SharedWheel(c).SmoothScroll;

    /// <summary>
    /// Choose which way a mouse's wheel goes. "Follow system" removes the choice. Like the Mac, this replaces an older "reverse"
    /// switch (so the two never disagree).
    /// </summary>
    public static void SetScrollDirection(AppConfig c, string kind, ScrollDirectionPreference pref)
    {
        // "Follow system" is kept only when it overrides a shared choice; otherwise it is simply no choice.
        var keepFollow = SharedWheel(c).ScrollDirection is { } shared && shared != ScrollDirectionPreference.FollowSystem;
        EditDevice(c, kind, dev =>
        {
            if (pref == ScrollDirectionPreference.FollowSystem && !keepFollow) dev.Remove("scrollDirection");
            else dev["scrollDirection"] = pref == ScrollDirectionPreference.Natural ? "natural" : pref == ScrollDirectionPreference.Traditional ? "traditional" : "followSystem";
            dev.Remove("reverseVerticalScroll");
            dev.Remove("reverseHorizontalScroll");
        });
    }

    /// <summary>Set a mouse's smooth scrolling. All defaults and off means nothing to keep, so the entry is removed.</summary>
    public static void SetSmoothScroll(AppConfig c, string kind, SmoothScrollSettings? settings)
    {
        // All defaults and off means nothing to keep, unless the shared choice is on and this mouse is opting out of it.
        var optingOut = SharedWheel(c).SmoothScroll is { Enabled: true };
        EditDevice(c, kind, dev =>
        {
            if (settings == null || (settings.Equals(new SmoothScrollSettings()) && !optingOut)) dev.Remove("smoothScroll");
            else dev["smoothScroll"] = JsonSerializer.SerializeToNode(settings, ConfigJson.Options);
        });
    }

    // ---- momentum (cursor coast and inertia scrolling)

    /// <summary>The momentum settings stored directly on a device, or null if it has none of its own.</summary>
    public static Momentum.MomentumSettings? OwnMomentum(AppConfig c, string kind) =>
        Read<Momentum.MomentumSettings>(DeviceObject(c, kind), "momentum");

    /// <summary>Momentum settings in force for a device. Trackpad follows shared inertia only when MomentumOnTrackpad is on; mice inherit the shared default.</summary>
    public static Momentum.MomentumSettings Momentum(AppConfig c, string? kind)
    {
        var sw = SharedWheel(c);
        if (kind == null) return sw.Momentum?.Clone() ?? new Momentum.MomentumSettings();
        if (kind == "trackpad")
        {
            var own = OwnMomentum(c, kind)?.Clone() ?? new Momentum.MomentumSettings();
            if (sw.MomentumOnTrackpad == true && sw.Momentum != null)
                own.Scroll = sw.Momentum.Scroll.Clone();
            return own;
        }
        return OwnMomentum(c, kind)?.Clone() ?? sw.Momentum?.Clone() ?? new Momentum.MomentumSettings();
    }

    /// <summary>Edit momentum for one device (or shared wheel when <paramref name="kind"/> is null), preserving opt-out records when shared settings are non-default.</summary>
    public static void EditMomentum(AppConfig c, string? kind, Action<Momentum.MomentumSettings> change)
    {
        if (kind == null)
        {
            UpdateSharedWheel(c, w =>
            {
                var value = w.Momentum?.Clone() ?? new Momentum.MomentumSettings();
                change(value);
                w.Momentum = value.Equals(new Momentum.MomentumSettings()) ? null : value;
            });
            return;
        }
        var isTrackpad = kind == "trackpad";
        var current = isTrackpad ? (OwnMomentum(c, kind)?.Clone() ?? new Momentum.MomentumSettings()) : Momentum(c, kind);
        change(current);
        var shared = SharedWheel(c).Momentum;
        var keep = !(current.Equals(new Momentum.MomentumSettings()) && (isTrackpad || shared == null || shared.Equals(new Momentum.MomentumSettings())));
        EditDevice(c, kind, dev =>
        {
            if (!keep) dev.Remove("momentum");
            else dev["momentum"] = JsonSerializer.SerializeToNode(current, ConfigJson.Options);
        });
    }

    public static void SetMomentumOnTrackpad(AppConfig c, bool on) =>
        UpdateSharedWheel(c, w => w.MomentumOnTrackpad = on ? true : null);
}
