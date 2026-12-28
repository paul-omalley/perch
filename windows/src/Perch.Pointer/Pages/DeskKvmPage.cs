using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Desk KVM Mode: external monitor brightness, contrast and input source over DDC/CI, opt-in Logitech Easy-Switch
/// host switching (0x1814 fn1), and named Desk KVM presets.
/// </summary>
internal sealed class DeskKvmPage : PresentingPageBase
{
    private string? message;
    private StatusTone messageTone = StatusTone.Info;
    private long quietUntil;
    private System.Windows.Threading.DispatcherTimer? settleTimer;

    private static readonly (string Label, string Code)[] InputChoices =
        DdcInputs.All.Select(i => (i.Name, i.Id)).ToArray();

    private static readonly (string Label, string Icon)[] IconChoices =
    {
        ("Dual screens", "display.2"),
        ("Single screen", "display"),
        ("Day", "sun.max"),
        ("Evening", "moon"),
        ("Quick", "bolt"),
        ("Preset", "sparkles"),
        ("Easy-Switch", "rectangle.connected.to.line.below"),
    };

    private static readonly (string Label, int? Channel)[] ChannelChoices =
    {
        ("Leave unchanged", null),
        ("Channel 1", 1),
        ("Channel 2", 2),
        ("Channel 3", 3),
    };

    public override string Id => "pointer.shared.deskkvm";
    public override string Title => "Desk KVM";
    public override SymbolRegular Icon => SymbolRegular.DualScreen24;
    public override int Order => 37;
    protected override string Detail => "Control external monitor brightness, contrast and input source over DDC/CI, optionally switch paired Logitech Easy-Switch hosts, and run named desk presets.";

    private static DeskKvmService? Service => PointerFeature.Current?.DeskKvm;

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

    private void EditSettings(Action<DeskKvmSettings> change, bool rebuild = true)
    {
        var copy = PointerConfig.Copy(Host.Config);
        PointerConfig.UpdateDeskKvm(copy, change);
        Host.UpdateConfig(copy);
        if (rebuild) Rebuild();
    }

    private void EditPreset(string id, Action<DeskKvmPreset> change, bool rebuild = true)
    {
        EditSettings(settings =>
        {
            var target = settings.Presets.FirstOrDefault(p => string.Equals(p.Id, id, StringComparison.OrdinalIgnoreCase));
            if (target != null) change(target);
        }, rebuild);
    }

    private void RunBackground(Func<Task<(bool Ok, string Message)>> work)
    {
        _ = Task.Run(async () =>
        {
            var (ok, text) = await work().ConfigureAwait(false);
            Host.RunOnUi(() =>
            {
                message = text;
                messageTone = ok ? StatusTone.Good : StatusTone.Warning;
                Rebuild();
            });
        });
    }

    private readonly Dictionary<string, System.Windows.Threading.DispatcherTimer> settling = new();

    /// <summary>A dragged slider reports every step, and a monitor is slow: write once, when it has rested.</summary>
    private void Settle(string key, Action write)
    {
        if (settling.Remove(key, out var earlier)) earlier.Stop();
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
        timer.Tick += (_, _) => { timer.Stop(); settling.Remove(key); write(); };
        settling[key] = timer;
        timer.Start();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        var service = Service;
        var settings = PointerConfig.DeskKvm(Host.Config);
        var monitors = service?.Monitors ?? Array.Empty<DeskKvmMonitorSnapshot>();
        var ddcMonitors = monitors.Where(m => m.DdcSupported).ToList();

        if (!string.IsNullOrEmpty(message))
            yield return Ui.Notice(message, messageTone);

        // 1. Monitors section (always has desk-kvm.monitors and desk-kvm.input anchors)
        var monitorRows = new List<UIElement>();
        var refreshLabel = service?.IsRefreshing == true ? "Refreshing…" : "Refresh monitors";
        monitorRows.Add(Ui.Row(
            ddcMonitors.Count == 0 ? "No DDC/CI monitors detected" : $"{ddcMonitors.Count} DDC/CI {(ddcMonitors.Count == 1 ? "monitor" : "monitors")} ready",
            "Built-in laptop panels do not expose DDC/CI. External monitors connected over DisplayPort, HDMI or USB-C do.",
            Ui.ButtonFor(refreshLabel, () => { if (service != null) _ = service.RefreshMonitorsAsync(); }, SymbolRegular.ArrowSync24))
            .Anchor("desk-kvm.monitors"));

        foreach (var mon in monitors)
        {
            if (!mon.DdcSupported)
            {
                monitorRows.Add(Ui.Row(mon.Name + (mon.IsPrimary ? " (Primary)" : ""), "DDC/CI not supported on this display.", new Border()));
                continue;
            }
            var id = mon.Id;
            var kind = mon.IsPrimary ? "Primary display" : "External display";
            monitorRows.Add(Ui.SliderRow($"{mon.Name}: brightness", mon.Hdr switch
                {
                    true => kind + ". HDR is on, so the monitor will usually ignore brightness and contrast.",
                    false => kind + ". HDR is off.",
                    _ => kind,
                },
                0, 100, mon.Brightness ?? 50,
                v => Settle("brightness:" + id, () => { if (service != null) RunBackground(() => service.SetBrightnessAsync((int)Math.Round(v), id)); }),
                v => $"{(int)Math.Round(v)}%", step: 5, unit: "%"));
            monitorRows.Add(Ui.SliderRow($"{mon.Name}: contrast", null,
                0, 100, mon.Contrast ?? 50,
                v => Settle("contrast:" + id, () => { if (service != null) RunBackground(() => service.SetContrastAsync((int)Math.Round(v), id)); }),
                v => $"{(int)Math.Round(v)}%", step: 5, unit: "%"));
        }

        if (ddcMonitors.Count > 0)
        {
            var first = ddcMonitors[0];
            var inputIdx = Math.Max(0, Array.FindIndex(InputChoices, c => string.Equals(c.Code, DdcInputs.CanonicalId(first.InputCode ?? -1), StringComparison.OrdinalIgnoreCase)));
            monitorRows.Add(Ui.ComboRow("Monitor input source",
                ddcMonitors.Count == 1 ? $"Current input on {first.Name}: {first.InputName ?? "unknown"}." : "Switches the selected input across DDC/CI monitors.",
                InputChoices, inputIdx, c => c.Label,
                choice => { if (service != null) RunBackground(() => service.SetInputAsync(choice.Code, "all")); },
                width: 170).Anchor("desk-kvm.input"));
        }
        else
        {
            monitorRows.Add(Ui.Row("Monitor input source", "Connect an external monitor with DDC/CI enabled in its on-screen menu to switch inputs (HDMI, DisplayPort or USB-C).", new Border())
                .Anchor("desk-kvm.input"));
        }

        yield return Ui.Section("Monitors", "Brightness, contrast and input source over DDC/CI.", monitorRows.ToArray());

        // 2. Logitech Easy-Switch (opt-in)
        var esRows = new List<UIElement>
        {
            Ui.ToggleRow("Allow Easy-Switch host switching",
                "Off by default. Switching host sends HID++ ChangeHost (0x1814 fn1), which disconnects the mouse from this PC immediately. Unpaired channels are always refused.",
                settings.AllowHostSwitch,
                on => EditSettings(s => s.AllowHostSwitch = on)).Anchor("desk-kvm.host-switch"),
        };

        var esDevices = service?.EasySwitchDevices() ?? Array.Empty<EasySwitchDeviceSnapshot>();
        if (esDevices.Count == 0)
        {
            esRows.Add(Ui.Notice("No connected Logitech Easy-Switch device detected right now.", StatusTone.Info));
        }
        else
        {
            foreach (var dev in esDevices)
            {
                var panel = new WrapPanel();
                foreach (var hostEntry in dev.Hosts)
                {
                    var ch = hostEntry.Index + 1;
                    var isCurrent = dev.Current == hostEntry.Index;
                    var label = string.IsNullOrWhiteSpace(hostEntry.Name)
                        ? $"Ch {ch} ({hostEntry.BusTitle})"
                        : $"Ch {ch}: {hostEntry.Name}";
                    if (isCurrent) label += " (here)";
                    var btn = Ui.ButtonFor(label, () =>
                    {
                        if (service != null) RunBackground(() => service.SwitchHostAsync(ch, dev.Kind));
                    }, SymbolRegular.PlugConnected24, accent: isCurrent);
                    btn.IsEnabled = settings.AllowHostSwitch && hostEntry.Paired && !isCurrent;
                    panel.Children.Add(btn);
                }
                esRows.Add(Ui.Row(dev.Name, $"Channel {dev.Current + 1} of {dev.Count}", panel));
            }
        }
        yield return Ui.Section("Logitech Easy-Switch", "Opt-in computer switching for paired Bolt and Bluetooth mice.", esRows.ToArray());

        // 3. Presets
        var starterPanel = new WrapPanel();
        starterPanel.Children.Add(Ui.ButtonFor("Switch to Mac", () => AddPreset(DeskKvmPresets.SwitchToMac(settings.Presets)), SymbolRegular.Add24));
        starterPanel.Children.Add(Ui.ButtonFor("Switch to PC", () => AddPreset(DeskKvmPresets.SwitchToPc(settings.Presets)), SymbolRegular.Add24));
        starterPanel.Children.Add(Ui.ButtonFor("Bright Day", () => AddPreset(DeskKvmPresets.BrightDay(settings.Presets)), SymbolRegular.Add24));
        starterPanel.Children.Add(Ui.ButtonFor("Evening", () => AddPreset(DeskKvmPresets.Evening(settings.Presets)), SymbolRegular.Add24));
        starterPanel.Children.Add(Ui.ButtonFor("New preset", () => AddPreset(new DeskKvmPreset
        {
            Name = DeskKvmNames.Unique("New preset", settings.Presets),
            Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all" } },
        }), SymbolRegular.Add24, accent: true));

        yield return Ui.Section("Desk KVM presets", "Presets apply monitor changes first and optional Easy-Switch host switching last.",
            Ui.Row("Add a preset", "Add a starter template or a blank preset. Presets can also be pinned to Home and run from the tray panel or CLI.", starterPanel)
                .Anchor("desk-kvm.presets"));

        foreach (var preset in settings.Presets)
            yield return PresetCard(preset, settings, service).Anchor("desk-kvm:" + preset.Id);
    }

    private void AddPreset(DeskKvmPreset preset)
    {
        EditSettings(s => s.Presets.Add(preset));
        message = $"Added {preset.Name}.";
        messageTone = StatusTone.Info;
    }

    private FrameworkElement PresetCard(DeskKvmPreset preset, DeskKvmSettings settings, DeskKvmService? service)
    {
        var id = preset.Id;
        var buttons = new WrapPanel();
        buttons.Children.Add(Ui.ButtonFor("Run", () =>
        {
            if (service != null) RunBackground(() => service.RunPresetAsync(id));
        }, SymbolRegular.Play24, accent: true));
        buttons.Children.Add(Ui.ButtonFor("Duplicate", () =>
        {
            var copy = preset.Clone();
            copy.Id = DeskKvmPreset.NewId();
            copy.Name = DeskKvmNames.Unique(preset.Name + " Copy", settings.Presets);
            EditSettings(s => s.Presets.Add(copy));
        }, SymbolRegular.Copy24));
        buttons.Children.Add(Ui.ButtonFor("Delete", () =>
        {
            var name = preset.Name;
            UndoableEdit.Do(Host, $"Deleted {name}", cfg => ConfigEdits.DeleteDeskKvmPreset(id, cfg) is { } undo ? undo.Restore : null,
                SymbolRegular.Delete24, afterUndo: () => Host.RunOnUi(Rebuild));
            Rebuild();
        }, SymbolRegular.Delete24));

        var action = preset.Monitors.FirstOrDefault() ?? new DeskKvmMonitorAction();
        var iconIdx = Math.Max(0, Array.FindIndex(IconChoices, c => string.Equals(c.Icon, preset.SafeIcon, StringComparison.Ordinal)));
        var chIdx = Math.Max(0, Array.FindIndex(ChannelChoices, c => c.Channel == preset.EasySwitchHost));

        var inputOptions = new[] { (Label: "Leave unchanged", Code: "") }.Concat(InputChoices).ToArray();
        var inputIdx = Math.Max(0, Array.FindIndex(inputOptions, c => string.Equals(c.Code, action.Input ?? "", StringComparison.OrdinalIgnoreCase)));

        void UpdateMonitor(Action<DeskKvmMonitorAction> edit)
        {
            EditPreset(id, p =>
            {
                if (p.Monitors.Count == 0) p.Monitors.Add(new DeskKvmMonitorAction());
                edit(p.Monitors[0]);
            }, rebuild: false);
        }

        return Ui.Section(preset.Name, preset.Summary(),
            Ui.Row("Actions", preset.Summary(), buttons),
            Ui.TextRow("Name", null, preset.Name, v =>
            {
                var trimmed = v.Trim();
                if (trimmed.Length == 0) return;
                quietUntil = Environment.TickCount64 + 450;
                EditPreset(id, p => p.Name = trimmed, rebuild: false);
                RebuildAfterSettle();
            }, width: 220),
            Ui.ComboRow("Icon", "Shown on Home and in Search.", IconChoices, iconIdx, c => c.Label,
                c => EditPreset(id, p => p.Icon = c.Icon), width: 170),
            Ui.TextRow("Target monitor", "all, a display id, name substring, or 1-based index.", action.Display, v =>
            {
                quietUntil = Environment.TickCount64 + 450;
                UpdateMonitor(m => m.Display = string.IsNullOrWhiteSpace(v) ? "all" : v.Trim());
                RebuildAfterSettle();
            }, width: 200),
            Ui.ComboRow("Input source", null, inputOptions, inputIdx, c => c.Label,
                c => { UpdateMonitor(m => m.Input = string.IsNullOrEmpty(c.Code) ? null : c.Code); Rebuild(); }, width: 170),
            Ui.TextRow("Brightness (0-100)", "Leave blank to leave unchanged.", action.Brightness?.ToString() ?? "", v =>
            {
                quietUntil = Environment.TickCount64 + 450;
                UpdateMonitor(m => m.Brightness = int.TryParse(v.Trim(), out var b) ? DdcInputs.ClampPercent(b) : null);
                RebuildAfterSettle();
            }, width: 100, placeholder: "Unchanged"),
            Ui.TextRow("Contrast (0-100)", "Leave blank to leave unchanged.", action.Contrast?.ToString() ?? "", v =>
            {
                quietUntil = Environment.TickCount64 + 450;
                UpdateMonitor(m => m.Contrast = int.TryParse(v.Trim(), out var c) ? DdcInputs.ClampPercent(c) : null);
                RebuildAfterSettle();
            }, width: 100, placeholder: "Unchanged"),
            Ui.ComboRow("Easy-Switch channel", "Runs last, only if Easy-Switch host switching is enabled above.", ChannelChoices, chIdx, c => c.Label,
                c => EditPreset(id, p => p.EasySwitchHost = c.Channel), width: 170));
    }
}
