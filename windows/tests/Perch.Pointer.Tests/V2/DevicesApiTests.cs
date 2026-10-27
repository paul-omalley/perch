using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// The devices area's pure parts: trigger and binding ids, the action spec both ways (against the picker's own conversion), profile resolution (against <c>AppConfig.Resolve</c>), export and import with
/// redaction, the chord text, and the device records. The Mac tests (DevicesApiTests.swift) hold the same cases, so the two builds do the same sums on the same shapes.
/// </summary>
public class DevicesApiTests
{
    private static JsonNode J(string text) => JsonNode.Parse(text)!;
    private static readonly (string Id, string Name)[] MacroList = { ("5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", "Sign off"), ("m", "M") };

    private static ActionContext Ctx => new()
    {
        Macros = MacroList, ParseShortcut = WinChord.Stored, DescribeShortcut = WinChord.Describe, Support = _ => null,
    };

    private static JsonNode? Built(string json) { var r = BindingCodec.BuildAction(J(json), Ctx); return r.Action; }
    private static string? Code(string json) { var r = BindingCodec.BuildAction(J(json), Ctx); return r.Ok ? null : Jx.Str(r.Problems[0]["code"]); }
    private static bool Same(JsonNode? a, JsonNode? b) => JsonNode.DeepEquals(a, b);

    // ---- ids

    [Fact]
    public void TriggerIdsRoundTrip()
    {
        var cases = new (TriggerRef, string)[] { (new("hidBit", 5), "hidBit-5"), (new("wheel", 0), "wheel-up"), (new("wheel", 3), "wheel-tiltRight"), (new("control", 0x53), "control-0x53"), (new("gesture", 30), "gesture-30"), (new("key", 105), "key-105") };
        foreach (var (t, text) in cases) { Assert.Equal(text, BindingCodec.TriggerId(t)); Assert.Equal(t, BindingCodec.ParseTrigger(text)); }
        Assert.Equal(new TriggerRef("control", 83), BindingCodec.ParseTrigger("control-83"));
        Assert.Equal(new TriggerRef("hidBit", 5), BindingCodec.ParseTrigger("hidBit:5"));
        foreach (var bad in new[] { "", "hidBit", "hidBit-", "hidBit-x", "wheel-9", "wheel-sideways", "mouse-1", "hidBit--1", "5" }) Assert.Null(BindingCodec.ParseTrigger(bad));
    }

    [Fact]
    public void BindingIdsAreDerivedAndParse()
    {
        var t = new TriggerRef("hidBit", 5);
        Assert.Equal("istPro~~hidBit-5", BindingCodec.BindingId("istPro", null, t));
        Assert.Equal("istPro~com.apple.Safari~hidBit-5", BindingCodec.BindingId("istPro", "com.apple.Safari", t));
        var p = BindingCodec.ParseBindingId("istPro~com.apple.Safari~hidBit-5")!.Value;
        Assert.Equal("istPro", p.Device); Assert.Equal("com.apple.Safari", p.App); Assert.Equal(t, p.Trigger);
        Assert.Null(BindingCodec.ParseBindingId("~~wheel-up")!.Value.Device);
        Assert.Null(BindingCodec.ParseBindingId("a~hidBit-5"));
        Assert.Null(BindingCodec.ParseBindingId("istPro~~nonsense"));
        Assert.Equal("odd~app.exe", BindingCodec.ParseBindingId("istPro~odd~app.exe~hidBit-1")!.Value.App);
        Assert.Equal("com.apple.Safari", BindingCodec.ParseProfileId("istPro~com.apple.Safari")!.Value.App);
        Assert.Null(BindingCodec.ParseProfileId("istPro~")!.Value.App);
    }

    private static BindingSnapshot SnapOf(AppConfig c) => new(c.Bindings.Select(b => JsonSerializer.SerializeToNode(b, ConfigJson.Options)!), c.Profiles.Select(p => JsonSerializer.SerializeToNode(p, ConfigJson.Options)!));

    [Fact]
    public void IdsSurviveALegacyConfigWithoutAnyId()
    {
        // A config written by an earlier version has no ids anywhere: ids come from scope and trigger, so nothing needs migrating and the file is never rewritten for them.
        var written = new AppConfig();
        written.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }) }, new BindingScope(DeviceKinds.IstPro));
        var text = ConfigStore.Encode(written);
        Assert.DoesNotContain("\"id\"", text);
        Assert.Equal(new[] { "istPro~~hidBit-6" }, BindingTable.Records(SnapOf(ConfigStore.Decode(text))).Select(r => r.Id).ToArray());
        Assert.Equal(new[] { "istPro~~hidBit-6" }, BindingTable.Records(SnapOf(ConfigStore.Decode(ConfigStore.Encode(ConfigStore.Decode(text))))).Select(r => r.Id).ToArray());
    }

    // ---- actions

    [Fact]
    public void EveryCatalogueEntryBuildsWhatThePickerBuilds()
    {
        var checkedCount = 0;
        foreach (var e in ActionCatalog.Entries)
        {
            if (e.Spec == null)
            {
                if (e.Id is not ("shortcut" or "launch" or "shell" or "text" or "macro" or "disable") && BindingCodec.BuildAction(J($"{{\"kind\":\"catalogue\",\"id\":\"{e.Id}\"}}"), Ctx) is { Ok: false } r) Assert.Equal("needs-details", Jx.Str(r.Problems[0]["code"]));
                continue;
            }
            var ui = ActionCatalog.SpecFor(e.Id)!;
            var mine = Built($"{{\"kind\":\"catalogue\",\"id\":\"{e.Id}\"}}")!;
            var uiJson = J(ConfigJson.Serialize(ui));
            // "Nothing" stores no preset in the picker's other path, so compare with it removed for that one entry.
            if (e.Id == ActionCatalog.Disable) uiJson["preset"] = null;
            Assert.True(Same(Normalise(mine), Normalise(uiJson)), $"{e.Id}: {mine.ToJsonString()} vs {uiJson.ToJsonString()}");
            var view = BindingCodec.ActionView(mine, Ctx);
            if (e.Id == ActionCatalog.Disable) { Assert.Equal("none", Jx.Str(view["kind"])); checkedCount++; continue; }
            Assert.True(Jx.Str(view["kind"]) == "catalogue" && Jx.Str(view["id"]) == e.Id, $"{e.Id} came back as {view.ToJsonString()}");
            checkedCount++;
        }
        Assert.True(checkedCount > 100);
    }

    /// <summary>The picker writes some members as null or an empty list where the file leaves them out: both read the same.</summary>
    private static string Normalise(JsonNode n)
    {
        var o = (JsonObject)n.DeepClone();
        foreach (var k in o.Where(kv => kv.Value == null || (kv.Value is JsonArray a && a.Count == 0)).Select(kv => kv.Key).ToList()) o.Remove(k);
        return JsonSerializer.Serialize(o.OrderBy(kv => kv.Key, StringComparer.Ordinal).ToDictionary(kv => kv.Key, kv => kv.Value?.ToJsonString()));
    }

    [Fact]
    public void ActionsBuildAndReadBack()
    {
        var shortcut = Built("{\"kind\":\"shortcut\",\"shortcut\":\"ctrl+alt+t\"}")!;
        Assert.Equal("ctrl+alt+t", Jx.Str(shortcut["target"])); Assert.Equal("shortcut", Jx.Str(shortcut["preset"]));
        var view = BindingCodec.ActionView(shortcut, Ctx);
        Assert.Equal("shortcut", Jx.Str(view["kind"])); Assert.Equal("ctrl+alt+t", Jx.Str(view["shortcut"]));
        Assert.True(Same(shortcut, BindingCodec.BuildAction(view, Ctx).Action));                 // a shown action can be sent back
        // A shortcut recorded on a Mac (a key code and modifiers) is kept as it is and reads back as the Windows chord.
        var mac = Built("{\"kind\":\"shortcut\",\"keyCode\":17,\"modifiers\":[\"control\",\"option\"]}")!;
        Assert.Equal(17, Nx.Int(mac["keyCode"]));
        var macro = Built("{\"kind\":\"macro\",\"target\":\"sign\"}")!;
        Assert.Equal("5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", Jx.Str(macro["target"]));
        Assert.Equal("Sign off", Jx.Str(BindingCodec.ActionView(macro, Ctx)["macro"]));
        var slow = Built("{\"kind\":\"pointerSpeed\",\"mode\":\"toggle\",\"speedPercent\":25}")!;
        Assert.Equal(0.25, Nx.Num(slow["speedFactor"]));
        Assert.Equal(25, Nx.Num(BindingCodec.ActionView(slow, Ctx)["speedPercent"]));
        var uiSlow = PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Toggle, 25);
        Assert.Equal("pointerSpeed", uiSlow.Kind); Assert.Equal(Jx.Str(slow["mode"]), uiSlow.Mode); Assert.Equal(uiSlow.SpeedFactor, Nx.Num(slow["speedFactor"]));
        var press = Built("{\"kind\":\"press\",\"longPressSeconds\":0.6,\"actions\":{\"short\":{\"kind\":\"catalogue\",\"id\":\"leftClick\"},\"long\":{\"kind\":\"catalogue\",\"id\":\"rightClick\"}}}")!;
        Assert.Equal(2, (press["press"]?["actions"] as JsonObject)!.Count);
        var uiPress = PointerActions.ForPress(ActionCatalog.SpecFor("leftClick"), ActionCatalog.SpecFor("rightClick"), 0.6);
        Assert.Equal(uiPress.Press!.Actions.Keys.OrderBy(k => k), new[] { "long", "short" });
        var g = Built("{\"kind\":\"gesture\",\"actions\":{\"tap\":{\"kind\":\"catalogue\",\"id\":\"leftClick\"},\"up\":{\"kind\":\"none\"}}}")!;
        Assert.Equal(new[] { "tap" }, (g["gesture"]?["actions"] as JsonObject)!.Select(kv => kv.Key).ToArray());      // "nothing" stores nothing, as the picker does
        Assert.True(Same(Built("{\"kind\":\"passthrough\"}"), J("{\"kind\":\"passthrough\"}")));
        Assert.True(Same(Built("{\"kind\":\"none\"}"), J("{\"kind\":\"none\"}")));
    }

    [Fact]
    public void BadActionsSayWhy()
    {
        Assert.Equal("not-allowed", Code("{\"kind\":\"fly\"}"));
        Assert.Equal("missing-kind", Code("{\"foo\":1}"));
        Assert.Equal("not-found", Code("{\"kind\":\"catalogue\",\"id\":\"nope\"}"));
        Assert.Equal("needs-details", Code("{\"kind\":\"catalogue\",\"id\":\"highlighter\"}"));
        Assert.Equal("unknown-member", Code("{\"kind\":\"catalogue\",\"id\":\"snapLeft\",\"colour\":\"red\"}"));
        Assert.Equal("unreadable", Code("{\"kind\":\"shortcut\",\"shortcut\":\"ctrl+banana\"}"));
        Assert.Equal("missing", Code("{\"kind\":\"shortcut\"}"));
        Assert.Equal("out-of-range", Code("{\"kind\":\"shortcut\",\"keyCode\":500}"));
        Assert.Equal("not-found", Code("{\"kind\":\"macro\",\"target\":\"nope\"}"));
        Assert.Equal("not-allowed", Code("{\"kind\":\"effects\",\"mode\":\"wiggle\"}"));
        Assert.Equal("out-of-range", Code("{\"kind\":\"pointerSpeed\",\"speedPercent\":2}"));
        Assert.Equal("missing", Code("{\"kind\":\"launch\"}"));
        Assert.Equal("out-of-range", Code("{\"kind\":\"mouseClick\",\"button\":9}"));
        Assert.Equal("not-allowed", Code("{\"kind\":\"media\",\"mediaKey\":\"teleport\"}"));
        Assert.Equal("out-of-range", Code("{\"kind\":\"gesture\",\"threshold\":5}"));
        Assert.Equal("not-allowed", Code("{\"kind\":\"gesture\",\"actions\":{\"sideways\":{\"kind\":\"none\"}}}"));
        Assert.Equal("not-allowed", Code("{\"kind\":\"gesture\",\"actions\":{\"tap\":{\"kind\":\"gesture\"}}}"));
        Assert.Equal("not-allowed", Code("{\"kind\":\"press\",\"actions\":{\"long\":{\"kind\":\"macro\",\"target\":\"Sign off\"}}}"));
        Assert.Equal("out-of-range", Code("{\"kind\":\"press\",\"longPressSeconds\":5}"));
    }

    [Fact]
    public void AnActionTheComputerCannotRunIsRefused()
    {
        var ctx = new ActionContext { Support = a => Jx.Str(a["kind"]) == "haptic" ? "No haptics here." : null };
        var r = BindingCodec.BuildAction(J("{\"kind\":\"haptic\",\"waveform\":3}"), ctx);
        Assert.False(r.Ok); Assert.Equal("not-supported-here", Jx.Str(r.Problems[0]["code"]));
    }

    [Fact]
    public void AnActionCanBeWrittenAsOneWord()
    {
        Assert.True(Same(BindingCodec.Shorthand("snapLeft"), J("{\"kind\":\"catalogue\",\"id\":\"snapLeft\"}")));
        Assert.True(Same(BindingCodec.Shorthand("shortcut:ctrl+alt+t"), J("{\"kind\":\"shortcut\",\"shortcut\":\"ctrl+alt+t\"}")));
        Assert.True(Same(BindingCodec.Shorthand("macro:Sign off"), J("{\"kind\":\"macro\",\"target\":\"Sign off\"}")));
        Assert.True(Same(BindingCodec.Shorthand("text:hello"), J("{\"kind\":\"typeText\",\"target\":\"hello\"}")));
        Assert.True(Same(BindingCodec.Shorthand("effects:toggle"), J("{\"kind\":\"effects\",\"mode\":\"toggle\"}")));
        Assert.True(Same(BindingCodec.Shorthand("none"), J("{\"kind\":\"none\"}")));
        Assert.True(Same(BindingCodec.Shorthand("{\"kind\":\"none\"}"), J("{\"kind\":\"none\"}")));
        Assert.Null(BindingCodec.Shorthand("")); Assert.Null(BindingCodec.Shorthand("shortcut:")); Assert.Null(BindingCodec.Shorthand("fly:away")); Assert.Null(BindingCodec.Shorthand("{broken"));
        Assert.True(BindingCodec.BuildAction(JsonValue.Create("snapLeft"), Ctx).Ok);
    }

    // ---- chords and subtitles

    [Fact]
    public void ChordTextReadsAndWritesTheWindowsWay()
    {
        Assert.Equal("ctrl+alt+t", WinChord.Normalise("Alt+Ctrl+T"));
        Assert.Equal("ctrl+shift+4", WinChord.Normalise("cmd+shift+4"));          // Command acts as Ctrl, as a Mac shortcut does here
        Assert.Equal("alt+f4", WinChord.Normalise("option+F4"));
        Assert.Equal("ctrl+win+left", WinChord.Normalise("control+meta+left"));
        Assert.Equal("ctrl+plus", WinChord.Normalise("ctrl++"));
        Assert.Null(WinChord.Normalise("ctrl")); Assert.Null(WinChord.Normalise("a+b")); Assert.Null(WinChord.Normalise("ctrl+banana")); Assert.Null(WinChord.Normalise(""));
        Assert.Equal("ctrl+alt+t", Jx.Str(WinChord.Stored("ctrl+alt+t")!["target"]));
        Assert.Equal("ctrl+alt+t", WinChord.Describe(J("{\"kind\":\"shortcut\",\"target\":\"alt+ctrl+t\"}")));
    }

    [Fact]
    public void ASubtitleGivesTransportBatteryAndFirmware()
    {
        var f = DeviceSubtitle.Parse("Bluetooth · 82% battery · firmware RBM21 v1.2");
        Assert.Equal("bluetooth", f.Transport); Assert.Equal(82, f.Battery); Assert.False(f.Charging); Assert.Equal("RBM21 v1.2", f.Firmware);
        var c = DeviceSubtitle.Parse("Bolt receiver · 40% charging");
        Assert.Equal("receiver", c.Transport); Assert.Equal(40, c.Battery); Assert.True(c.Charging);
        var none = DeviceSubtitle.Parse("A VIA keyboard that Perch has no key layout for yet");
        Assert.Null(none.Transport); Assert.Null(none.Battery); Assert.Null(none.Firmware);
        Assert.Equal("usb", DeviceSubtitle.Parse("Vial keyboard over USB").Transport);
        Assert.Null(DeviceSubtitle.Parse(null).Battery);
    }

    // ---- profile resolution

    private static AppConfig Config()
    {
        var c = new AppConfig();
        c.Bindings.Add(new ButtonBinding(new Trigger(Trigger.Control, 0x53), new ActionSpec(ActionKinds.MouseClick) { Button = 3 }));
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }), new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.None)), new ButtonBinding(Trigger.WheelNotch(WheelDirection.Up), new ActionSpec("macro") { Target = "m" }) }, new BindingScope(DeviceKinds.IstPro));
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.System) { SystemAction = "snapLeft" }), new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.Passthrough)) }, new BindingScope(DeviceKinds.IstPro, "chrome.exe"), "Chrome");
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(7), new ActionSpec(ActionKinds.System) { SystemAction = "maximise" }) }, new BindingScope(null, "chrome.exe"), "Chrome");
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.System) { SystemAction = "snapRight" }) }, new BindingScope(DeviceKinds.MxMaster3S));
        return c;
    }

    [Fact]
    public void EffectiveBindingsMatchTheEngine()
    {
        var c = Config(); var snap = SnapOf(c);
        foreach (var (device, app) in new (string, string?)[] { ("istPro", null), ("istPro", "chrome.exe"), ("istPro", "notepad.exe"), ("mxMaster3S", "chrome.exe"), ("mxMaster3S", null), ("huge", null) })
        {
            var engine = c.Resolve(device, app);
            var mine = BindingTable.Effective(snap, device, app);
            Assert.Equal(engine.Pairs.Select(p => new TriggerRef(p.Key.Kind, p.Key.Value)).ToHashSet(), mine.Select(m => m.Record.Trigger).ToHashSet());
            foreach (var (r, _) in mine) Assert.True(Same(r.Stored, JsonSerializer.SerializeToNode(engine.For(new Trigger(r.Trigger.Kind, r.Trigger.Value)), ConfigJson.Options)), $"{device} in {app}: {r.Id}");
        }
        var inChrome = BindingTable.Effective(snap, "istPro", "chrome.exe");
        Assert.Equal("own", inChrome.First(m => m.Record.Trigger == new TriggerRef("hidBit", 5)).Source);
        Assert.Equal("inherited-app", inChrome.First(m => m.Record.Trigger == new TriggerRef("hidBit", 7)).Source);
        Assert.Equal("inherited-device", inChrome.First(m => m.Record.Trigger.Kind == "wheel").Source);
        Assert.Equal("inherited-global", inChrome.First(m => m.Record.Trigger.Kind == "control").Source);
        Assert.DoesNotContain(inChrome, m => m.Record.Trigger == new TriggerRef("hidBit", 6));          // a passthrough reads as none
    }

    [Fact]
    public void SettingOwnBindingsFollowsTheAppsRules()
    {
        var c = Config(); var snap = SnapOf(c);
        foreach (var scope in new[] { new BindingScope(DeviceKinds.IstPro), new BindingScope(DeviceKinds.IstPro, "chrome.exe"), new BindingScope("huge"), new BindingScope("huge", "x.exe"), new BindingScope(null, "q.exe") })
        {
            c.SetOwnBindings(Array.Empty<ButtonBinding>(), scope);
            BindingTable.SetOwn(snap, scope, Array.Empty<JsonNode>());
            Assert.Equal(c.Profiles.Count, snap.Profiles.Count);          // an empty device profile is dropped, an empty app profile stays
        }
    }

    [Fact]
    public void MovingKeepsEverythingElse()
    {
        var l = new List<JsonNode> { JsonValue.Create("a")!, JsonValue.Create("b")!, JsonValue.Create("c")!, JsonValue.Create("d")! };
        Assert.Equal(new[] { "b", "c", "a", "d" }, BindingTable.Moved(l, 0, 2).Select(n => Jx.Str(n)!).ToArray());
        Assert.Equal(new[] { "d", "a", "b", "c" }, BindingTable.Moved(l, 3, 0).Select(n => Jx.Str(n)!).ToArray());
        Assert.Equal(new[] { "a", "b", "c", "d" }, BindingTable.Moved(l, 1, 1).Select(n => Jx.Str(n)!).ToArray());
    }

    // ---- export and import

    private static BindingPorts.ImportOutcome Plan(JsonNode file, BindingSnapshot into, string policy = "skip", bool allow = false) =>
        BindingPorts.Plan(file, into, new HashSet<string> { "istPro", "mxMaster3S", "huge" }, policy, allow, Ctx, t => t.EndsWith(".exe") ? t.ToLowerInvariant() : null, "chrome.exe", _ => new List<ControlFact>());

    [Fact]
    public void ExportRedactsAndImportRoundTrips()
    {
        var c = Config();
        c.SetOwnBindings(new[]
        {
            new ButtonBinding(Trigger.Button(2), new ActionSpec(ActionKinds.Launch) { Target = "/Applications/Safari.app", Preset = "launch" }),
            new ButtonBinding(Trigger.Button(3), new ActionSpec(ActionKinds.Gesture) { Gesture = JsonSerializer.SerializeToElement(new GestureSpec { Actions = { ["tap"] = new ActionSpec(ActionKinds.TypeText) { Target = "secret", Preset = "text" } } }, ConfigJson.Options) }),
        }, new BindingScope("huge"));
        var snap = SnapOf(c);
        var records = BindingTable.Records(snap).Where(r => r.Scope.Device != null).ToList();
        var redacted = records.Select(r => BindingPorts.ExportItem(r, new List<ControlFact>(), Ctx, false).Item).ToList();
        var launch = redacted.First(i => Jx.Str(i["id"]) == "huge~~hidBit-2");
        Assert.Null(launch["action"]!["target"]); Assert.Equal("action.target", Jx.Str(launch["_redacted"]![0]));
        var gesture = redacted.First(i => Jx.Str(i["id"]) == "huge~~hidBit-3");
        Assert.Equal("action.actions.tap.target", Jx.Str(gesture["_redacted"]![0]));
        Assert.DoesNotContain("secret", gesture.ToJsonString()); Assert.DoesNotContain("Safari.app", launch.ToJsonString());
        var file = BindingPorts.ExportFile(redacted, true, false, "Perch", "x", "windows", "2026-10-27T09:00:00+11:00");
        Assert.True(Jx.Bool(file["redacted"]));
        Assert.Equal(ErrorCode.ValidationFailed, Assert.Throws<ApiFailure>(() => Plan(file, new BindingSnapshot())).Failure.Code);
        var good = Plan(file, new BindingSnapshot(), allow: true);
        var bad = good.Plan.Where(p => (p["problems"] as JsonArray)!.Count > 0).ToList();
        Assert.True(bad.Count == 0, string.Join(" | ", bad.Select(b => b.ToJsonString())));
        Assert.Equal(records.Count, good.Created);
        var back = BindingTable.Records(good.NewSnap);
        Assert.Equal(records.Select(r => r.Id).ToHashSet(), back.Select(r => r.Id).ToHashSet());
        Assert.Equal("", Jx.Str(back.First(r => r.Id == "huge~~hidBit-2").Stored["action"]!["target"]));
        string ViewOf(BindingRecord r) => BindingCodec.ActionView(r.Stored["action"]!, Ctx).ToJsonString();
        foreach (var r in back.Where(r => r.Id is not ("huge~~hidBit-2" or "huge~~hidBit-3"))) Assert.Equal(ViewOf(records.First(x => x.Id == r.Id)), ViewOf(r));
        var full = BindingPorts.ExportFile(records.Select(r => BindingPorts.ExportItem(r, new List<ControlFact>(), Ctx, true).Item), true, true, "Perch", "x", "windows", "t");
        var round = Plan(full, new BindingSnapshot());
        Assert.Equal(records.Count, round.Created);
        foreach (var r in BindingTable.Records(round.NewSnap)) Assert.Equal(ViewOf(records.First(x => x.Id == r.Id)), ViewOf(r));
        var skip = Plan(full, snap);
        Assert.Equal(0, skip.Created); Assert.Equal(0, skip.Replaced); Assert.False(skip.WouldChange);
        Assert.Equal(records.Count, Plan(full, snap, "replace").Replaced);
        Assert.Equal(records.Count - 2, Plan(file, snap, "replace", true).Replaced);
        Assert.Equal(ErrorCode.ValidationFailed, Assert.Throws<ApiFailure>(() => Plan(full, snap, "rename")).Failure.Code);
    }

    [Fact]
    public void ImportReportsBadItemsAndKeepsTheRest()
    {
        var file = J("{\"format\":\"perch.export\",\"version\":1,\"kind\":\"bindings\",\"items\":[" +
            "{\"scope\":{\"device\":\"istPro\"},\"trigger\":\"hidBit-2\",\"action\":{\"kind\":\"catalogue\",\"id\":\"leftClick\"}}," +
            "{\"scope\":{\"device\":\"istPro\",\"app\":\"chrome.exe\"},\"trigger\":\"hidBit-2\",\"action\":{\"kind\":\"none\"}}," +
            "{\"scope\":{},\"trigger\":\"hidBit-2\",\"action\":{\"kind\":\"none\"}}," +
            "{\"scope\":{\"device\":\"istPro\"},\"trigger\":\"wat\",\"action\":{\"kind\":\"none\"}}," +
            "{\"scope\":{\"device\":\"ghost\"},\"trigger\":\"hidBit-2\",\"action\":{\"kind\":\"none\"}},5]}");
        var o = BindingPorts.Plan(file, new BindingSnapshot(), new HashSet<string> { "istPro" }, "skip", false, Ctx, t => t.EndsWith(".exe") ? null : t, "x.y", _ => new List<ControlFact>());
        Assert.Equal(2, Nx.Int(o.Summary["create"])); Assert.Equal(4, Nx.Int(o.Summary["invalid"]));
        Assert.Equal("This item is not an object.", Jx.Str(o.Plan.Last()["problems"]![0]));
        Assert.True(Jx.Bool(o.Plan[4]["noTargetHere"]));          // a device this computer has never seen is still imported, and said so
    }

    [Fact]
    public void ChangesAreDiffed()
    {
        var a = SnapOf(Config());
        var c = Config();
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.None)), new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }) }, new BindingScope(DeviceKinds.IstPro));
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.System) { SystemAction = "snapRight" }), new ButtonBinding(Trigger.Button(1), new ActionSpec(ActionKinds.None)) }, new BindingScope(DeviceKinds.MxMaster3S));
        var changes = BindingPorts.Diff(a, SnapOf(c));
        Assert.Equal(new[] { "move istPro~~hidBit-5", "move istPro~~hidBit-6", "delete istPro~~wheel-up", "create mxMaster3S~~hidBit-1" }, changes.Select(x => $"{x.Action} {x.Id}").ToArray());
        Assert.Empty(BindingPorts.Diff(a, a));
    }

    // ---- devices

    [Fact]
    public void DeviceRecordsFromFacts()
    {
        var snap = SnapOf(Config());
        var fact = new DeviceFact
        {
            Id = "istPro", Name = "IST Pro", Maker = "ELECOM", Family = "trackball", Connected = true, Transport = "usb", BuiltIn = true, VendorId = 0x056e, ProductId = 0x1a9, BatteryPercent = 80, Charging = true,
            Firmware = "1.04", Pages = { "buttons" }, Controls = { new ControlFact("hidBit", 5, "Button 6") }, HasOwnSettings = true,
        };
        var entry = DeviceRecords.ListEntry(fact, snap);
        Assert.Equal("056e", Jx.Str(entry["vendorId"])); Assert.Equal("01a9", Jx.Str(entry["productId"]));
        Assert.Equal(5, Nx.Int(entry["bindingCount"])); Assert.Equal(1, Nx.Int(entry["appProfileCount"]));
        Assert.Equal(80, Nx.Int(entry["battery"]!["percent"])); Assert.Equal("connected", Jx.Str(entry["state"]));
        var show = DeviceRecords.Show(fact, snap, Ctx);
        var control = show["controls"]![0]!;
        Assert.Equal("istPro~~hidBit-5", Jx.Str(control["bindingId"])); Assert.Equal("Mission Control", Jx.Str(control["action"])); Assert.Equal("HID bit 5 (button 6)", Jx.Str(control["hardwareId"]));
        Assert.Equal("perch setting list --device istPro", Jx.Str(show["settings"]!["command"]));
        var none = DeviceRecords.ListEntry(new DeviceFact { Id = "x", Name = "X" }, snap);
        Assert.Null(none["battery"]); Assert.False(Jx.Bool(none["hasOwnBindings"])); Assert.Null(none["firmware"]);
        Assert.Equal("keyboard", DeviceRecords.FamilyOf("kbd-1-2")); Assert.Equal("trackpad", DeviceRecords.FamilyOf("trackpad")); Assert.Equal("trackball", DeviceRecords.FamilyOf("istPro", true));
    }

    [Fact]
    public void DeviceNamesFollowTheOneLookupRule()
    {
        var list = new[] { ("istPro", "IST Pro"), ("usb-1-2", "IST mouse"), ("mxMaster3S", "MX Master 3S") };
        string? Id(string text) { try { return Ref.Resolve(list, text, "device", d => d.Item1, d => d.Item2).Item.Item1; } catch (ApiFailure) { return null; } }
        Assert.Equal("istPro", Id("istPro")); Assert.Equal("istPro", Id("ist pro")); Assert.Equal("mxMaster3S", Id("mx")); Assert.Null(Id("ist")); Assert.Null(Id("master"));
    }
}
