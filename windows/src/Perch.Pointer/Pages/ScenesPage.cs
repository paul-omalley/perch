using System.Windows;
using System.Windows.Controls;
using Perch.Core.Design;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Perch.Pointer.WindowTools;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Scenes: reversible bundles of presenting tools, audio devices and an optional workspace. Turning a scene off restores every setting it changed;
/// apps opened by a workspace are left running.
/// </summary>
internal sealed class ScenesPage : PresentingPageBase
{
    private string? message;
    private StatusTone messageTone = StatusTone.Info;
    private long quietUntil;
    private System.Windows.Threading.DispatcherTimer? settleTimer;

    private static readonly (string Value, string Label)[] TriChoices =
    {
        ("leave", "Leave as is"),
        ("on", "On"),
        ("off", "Off"),
    };

    private static readonly (string Icon, string Label)[] IconChoices =
    {
        ("sparkles", "Sparkles"),
        ("video", "Camera"),
        ("mic", "Microphone"),
        ("moon", "Moon"),
        ("cup.and.saucer", "Coffee"),
        ("play.rectangle", "Presentation"),
        ("bolt", "Bolt"),
        ("headphones", "Headphones"),
    };

    private static readonly int[] KeepAwakeDurations = { 0, 30, 60, 90, 120, 240, 480 };

    public override string Id => "pointer.shared.scenes";
    public override string Title => "Scenes";
    public override SymbolRegular Icon => SymbolRegular.Sparkle24;
    public override int Order => 38;
    protected override string Detail => "Group presenting tools, audio devices and a workspace into one reversible switch. Exiting a scene restores every setting it changed.";

    private static SceneService? Service => PointerFeature.Current?.Scenes;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        void OnConfig() { if (Environment.TickCount64 >= quietUntil) changed(); }
        if (s != null) s.Changed += changed;
        Host.ConfigChanged += OnConfig;
        stop = () =>
        {
            if (s != null) s.Changed -= changed;
            Host.ConfigChanged -= OnConfig;
        };
    }

    private void RebuildAfterSettle()
    {
        quietUntil = Environment.TickCount64 + 450;
        settleTimer?.Stop();
        settleTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        settleTimer.Tick += (_, _) => { settleTimer?.Stop(); Rebuild(); };
        settleTimer.Start();
    }

    public override void Closed()
    {
        settleTimer?.Stop();
        settleTimer = null;
        base.Closed();
    }

    private void EditScenes(Action<List<PerchScene>> change, bool rebuild = true)
    {
        var copy = SceneStore.Edit(Host.Config, change);
        Host.UpdateConfig(copy);
        if (rebuild) Rebuild();
    }

    private void UpdateScene(string id, Action<PerchScene> change, bool rebuild = false)
    {
        EditScenes(list =>
        {
            var s = list.FirstOrDefault(x => string.Equals(x.Id, id, StringComparison.OrdinalIgnoreCase));
            if (s != null) change(s);
        }, rebuild);
    }

    protected override IEnumerable<UIElement> Sections()
    {
        var service = Service;
        var scenes = SceneStore.Read(Host.Config);
        var workspaces = WorkspaceStore.Read(Host.Config);
        var audioRows = PointerFeature.AudioRows();
        var active = service?.Status ?? new SceneStatus(false);

        if (active.Active)
        {
            var row = Ui.Row($"Active scene: {active.Name}",
                active.ActivatedBy == "auto" ? "Started automatically by a running app. Exiting restores your previous settings." : "Exiting restores every setting this scene changed. Workspace apps stay open.",
                Ui.ButtonFor("Exit & restore", () => { service?.Deactivate(manual: true); Rebuild(); }, SymbolRegular.ArrowReset24, accent: true));
            yield return Ui.Section(null, null, row);
        }

        if (message != null)
            yield return Ui.Notice(message, messageTone);

        var actions = new WrapPanel();
        actions.Children.Add(Ui.ButtonFor("New scene", () =>
        {
            var fresh = new PerchScene { Id = SceneStore.NewId(), Name = SceneNames.Unique("New Scene", scenes) };
            EditScenes(list => list.Add(fresh));
            message = $"Created {fresh.Name}. Choose what it should switch below.";
            messageTone = StatusTone.Info;
        }, SymbolRegular.Add24, accent: true));
        actions.Children.Add(Ui.ButtonFor("Add Live Demo", () => AddPreset(ScenePresets.LiveDemo(scenes)), SymbolRegular.Play24));
        actions.Children.Add(Ui.ButtonFor("Add Recording", () => AddPreset(ScenePresets.Recording(scenes)), SymbolRegular.Video24));
        actions.Children.Add(Ui.ButtonFor("Add Focus", () => AddPreset(ScenePresets.Focus(scenes)), SymbolRegular.WeatherMoon24));

        yield return Ui.Section("Scenes",
            "Run a scene here, from the tray panel, from a Home quick action, or with perch scene toggle --name \"Name\". Scenes sync across Macs and PCs.",
            Ui.Row("Create or add a starter preset", null, actions));

        if (scenes.Count == 0)
        {
            yield return Ui.Notice("You have no scenes yet. Create one or add a starter preset above.", StatusTone.Info);
            yield break;
        }

        if (scenes.Count >= 2)
        {
            var column = new ReorderableColumn<PerchScene>(scenes, OrderRow, s => s.Name, (from, to) =>
            {
                quietUntil = Environment.TickCount64 + 450;
                EditScenes(list =>
                {
                    var moved = ReorderMath.Moved(list, from, to);
                    list.Clear();
                    list.AddRange(moved);
                }, rebuild: false);
                RebuildAfterSettle();
            });
            yield return Ui.Section("Change the order", "Drag the handle to reorder scenes. The tray panel and Home follow this order.", column);
        }

        foreach (var scene in scenes)
            yield return SceneCard(scene, active, workspaces, audioRows, service).Anchor("scene:" + scene.Id);
    }

    private void AddPreset(PerchScene preset)
    {
        EditScenes(list => list.Add(preset));
        message = $"Added {preset.Name}. Adjust any setting or audio device below.";
        messageTone = StatusTone.Info;
    }

    private static FrameworkElement OrderRow(PerchScene s)
    {
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 6, 0, 6) };
        text.Children.Add(Ui.Text(s.Name, 14, FontWeights.SemiBold, wrap: false));
        text.Children.Add(Ui.Text(s.Summary(), 12, null, secondary: true, wrap: false));
        return text;
    }

    private FrameworkElement SceneCard(PerchScene s, SceneStatus active, IReadOnlyList<Workspace> workspaces,
        IReadOnlyList<Perch.Pointer.Core.Audio.AudioPageRow> audioRows, SceneService? service)
    {
        var id = s.Id;
        var isActive = active.Active && string.Equals(active.Id, id, StringComparison.OrdinalIgnoreCase);
        var rows = new List<UIElement>();

        var buttons = new WrapPanel();
        if (isActive)
        {
            buttons.Children.Add(Ui.ButtonFor("Exit & restore", () => { service?.Deactivate(manual: true); Rebuild(); }, SymbolRegular.ArrowReset24, accent: true));
        }
        else
        {
            buttons.Children.Add(Ui.ButtonFor("Activate", () =>
            {
                if (service == null) return;
                var (ok, text, _) = service.Activate(id, by: "manual");
                message = ok ? null : text;
                messageTone = ok ? StatusTone.Info : StatusTone.Warning;
                Rebuild();
            }, SymbolRegular.Play24, accent: true));
        }
        buttons.Children.Add(Ui.ButtonFor("Duplicate", () =>
        {
            var copy = s.Clone();
            copy.Id = SceneStore.NewId();
            copy.Name = SceneNames.Unique(s.Name + " Copy", SceneStore.Read(Host.Config));
            EditScenes(list => list.Add(copy));
        }, SymbolRegular.Copy24));
        buttons.Children.Add(Ui.ButtonFor("Delete", () =>
        {
            var name = s.Name;
            UndoableEdit.Do(Host, $"Deleted {name}", cfg => ConfigEdits.DeleteScene(id, cfg) is { } undo ? undo.Restore : null,
                SymbolRegular.Delete24, afterUndo: () => Host.RunOnUi(Rebuild));
            Rebuild();
        }, SymbolRegular.Delete24));
        rows.Add(Ui.Row(isActive ? "Active now" : "Actions", s.Summary(), buttons));

        rows.Add(Ui.TextRow("Name", null, s.Name, v =>
        {
            var trimmed = v.Trim();
            if (trimmed.Length > 0) UpdateScene(id, x => x.Name = trimmed, rebuild: false);
        }, width: 240));

        var iconIndex = Math.Max(0, Array.FindIndex(IconChoices, c => string.Equals(c.Icon, s.SafeIcon, StringComparison.Ordinal)));
        rows.Add(Ui.ComboRow("Icon", "Shown on Home and in the tray panel.", IconChoices, iconIndex, c => c.Label, c => UpdateScene(id, x => x.Icon = c.Icon, rebuild: true), width: 180));

        // Tools (tri-state: leave as is, on, off)
        UIElement Tri(string title, bool? current, Action<bool?> set)
        {
            var idx = current == true ? 1 : current == false ? 2 : 0;
            return Ui.ComboRow(title, null, TriChoices, idx, c => c.Label, c => set(c.Value == "on" ? true : c.Value == "off" ? false : null), width: 150);
        }

        rows.Add(Tri("Keep Awake", s.KeepAwake, v => UpdateScene(id, x => x.KeepAwake = v, rebuild: true)));
        if (s.KeepAwake == true)
        {
            var durIdx = Math.Max(0, Array.IndexOf(KeepAwakeDurations, s.KeepAwakeMinutes ?? 0));
            rows.Add(Ui.ComboRow("Keep Awake duration", null, KeepAwakeDurations, durIdx,
                m => m == 0 ? "Use default time" : KeepAwakeSettings.Title(m),
                m => UpdateScene(id, x => x.KeepAwakeMinutes = m == 0 ? null : m), width: 180));
        }
        rows.Add(Tri("Hide Desktop", s.HideDesktop, v => UpdateScene(id, x => x.HideDesktop = v)));
        rows.Add(Tri("Focus Dim", s.FocusDim, v => UpdateScene(id, x => x.FocusDim = v)));
        rows.Add(Tri("Mirror", s.Mirror, v => UpdateScene(id, x => x.Mirror = v)));
        rows.Add(Tri("Cursor ring", s.CursorRing, v => UpdateScene(id, x => x.CursorRing = v)));
        rows.Add(Tri("Keystrokes", s.Keystrokes, v => UpdateScene(id, x => x.Keystrokes = v)));
        rows.Add(Tri("Cursor Wrap", s.CursorWrap, v => UpdateScene(id, x => x.CursorWrap = v)));
        rows.Add(Tri("Auto Hide Cursor", s.AutoHideCursor, v => UpdateScene(id, x => x.AutoHideCursor = v)));
        rows.Add(Tri("Find my pointer", s.Spotlight, v => UpdateScene(id, x => x.Spotlight = v)));
        rows.Add(Tri("Teleprompter", s.Teleprompter, v => UpdateScene(id, x => x.Teleprompter = v)));
        rows.Add(Tri("Cover boxes", s.CoverBoxes, v => UpdateScene(id, x => x.CoverBoxes = v)));

        // Audio
        var outItems = new List<(string? Value, string Label)> { (null, "Leave as is") };
        foreach (var r in audioRows.Where(r => r.Connected && r.HasOutput)) outItems.Add((r.Name, r.Name));
        if (!string.IsNullOrEmpty(s.AudioOutput) && !outItems.Any(i => string.Equals(i.Value, s.AudioOutput, StringComparison.OrdinalIgnoreCase)))
            outItems.Add((s.AudioOutput, $"{s.AudioOutput} (not connected)"));
        var outIdx = Math.Max(0, outItems.FindIndex(i => string.Equals(i.Value, s.AudioOutput, StringComparison.OrdinalIgnoreCase)));
        rows.Add(Ui.ComboRow("Audio output", "Stored by device name so scenes work across Mac and PC.", outItems, outIdx, i => i.Label,
            i => UpdateScene(id, x => x.AudioOutput = i.Value), width: 240));

        var inItems = new List<(string? Value, string Label)> { (null, "Leave as is") };
        foreach (var r in audioRows.Where(r => r.Connected && r.HasInput)) inItems.Add((r.Name, r.Name));
        if (!string.IsNullOrEmpty(s.AudioInput) && !inItems.Any(i => string.Equals(i.Value, s.AudioInput, StringComparison.OrdinalIgnoreCase)))
            inItems.Add((s.AudioInput, $"{s.AudioInput} (not connected)"));
        var inIdx = Math.Max(0, inItems.FindIndex(i => string.Equals(i.Value, s.AudioInput, StringComparison.OrdinalIgnoreCase)));
        rows.Add(Ui.ComboRow("Audio input", "Stored by device name so scenes work across Mac and PC.", inItems, inIdx, i => i.Label,
            i => UpdateScene(id, x => x.AudioInput = i.Value), width: 240));

        var muteChoices = new[] { ("leave", "Leave as is"), ("mute", "Mute"), ("unmute", "Unmute") };
        var muteIdx = s.AudioInputMute == true ? 1 : s.AudioInputMute == false ? 2 : 0;
        rows.Add(Ui.ComboRow("Microphone mute", null, muteChoices, muteIdx, c => c.Item2,
            c => UpdateScene(id, x => x.AudioInputMute = c.Item1 == "mute" ? true : c.Item1 == "unmute" ? false : null), width: 150));

        // Workspace
        var wsItems = new List<(string? Id, string Label)> { (null, "None") };
        foreach (var w in workspaces) wsItems.Add((w.Id, w.Name));
        if (!string.IsNullOrEmpty(s.WorkspaceId) && !wsItems.Any(i => string.Equals(i.Id, s.WorkspaceId, StringComparison.OrdinalIgnoreCase)))
            wsItems.Add((s.WorkspaceId, "Missing workspace"));
        var wsIdx = Math.Max(0, wsItems.FindIndex(i => string.Equals(i.Id, s.WorkspaceId, StringComparison.OrdinalIgnoreCase)));
        rows.Add(Ui.ComboRow("Workspace", "Apps opened by a workspace are never closed when exiting the scene.", wsItems, wsIdx, i => i.Label,
            i => UpdateScene(id, x => x.WorkspaceId = i.Id), width: 240));

        // Auto-trigger
        rows.Add(Ui.ToggleRow("Activate automatically for apps", "Never overrides a scene you turned on by hand.", s.AutoActivate,
            v => UpdateScene(id, x => x.AutoActivate = v, rebuild: true)));
        if (s.AutoActivate)
        {
            rows.Add(Ui.TextRow("Trigger apps", "Comma-separated app names (for example: Zoom, Teams, obs64).",
                string.Join(", ", s.TriggerApps),
                text => UpdateScene(id, x => x.TriggerApps = text.Split(',', StringSplitOptions.RemoveEmptyEntries)
                    .Select(t => t.Trim()).Where(t => t.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToList()),
                width: 260, placeholder: "Zoom, Teams, OBS"));

            var runningApps = KeepAwakeService.RunningApps().Select(a => a.Name)
                .Where(n => !string.IsNullOrWhiteSpace(n) && !s.TriggerApps.Any(t => string.Equals(t, n, StringComparison.OrdinalIgnoreCase)))
                .Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(n => n, StringComparer.OrdinalIgnoreCase).ToList();
            if (runningApps.Count > 0)
            {
                var choices = new List<string> { "Add a running app..." };
                choices.AddRange(runningApps);
                rows.Add(Ui.ComboRow("Quick add app", null, choices, 0, c => c, c =>
                {
                    if (c == choices[0]) return;
                    UpdateScene(id, x =>
                    {
                        if (!x.TriggerApps.Any(t => string.Equals(t, c, StringComparison.OrdinalIgnoreCase)))
                            x.TriggerApps.Add(c);
                    }, rebuild: true);
                }, width: 220));
            }
        }

        return Ui.Section(s.Name, s.Summary(), rows.ToArray());
    }
}
