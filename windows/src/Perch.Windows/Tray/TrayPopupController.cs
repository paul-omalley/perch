using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Perch.Core.Design.Material;
using Perch.Core.Tray;
using Perch.Platform;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Windows.Engine;
using Perch.Windows.Pages;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;
using WF = System.Windows.Forms;
using Control = System.Windows.Controls.Control;
using MessageBoxButton = System.Windows.MessageBoxButton;
using TextBlock = System.Windows.Controls.TextBlock;
using RectD = Perch.Core.Design.Material.RectD;

namespace Perch.Windows.Tray;

/// <summary>
/// Manages the WPF Material 3 Expressive popup tray panel: positioning near the notification area icon via
/// Shell_NotifyIconGetRect (with cursor fallback), 250ms click-vs-deactivate debounce, 0.5s live refresh while open,
/// drill-in navigation, and action dispatch.
/// </summary>
internal sealed class TrayPopupController : IDisposable
{
    private readonly PerchEngine engine;
    private readonly FeatureHost features;
    private readonly Action<string?> showPage;
    private readonly Action quit;
    private readonly Func<WF.NotifyIcon?> notifyIcon;

    private TrayPopupWindow? popup;
    private readonly MenuPanelNavigation navigation = new();
    private readonly DispatcherTimer refreshTimer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private DateTime lastDeactivatedUtc = DateTime.MinValue;
    private bool isOpen;
    private readonly Dictionary<string, TrayPanelRow> pageLookup = new();
    private string? lastRenderSignature;

    /// <summary>Extension hooks for Audio (Phase 5) and Teleprompter (Phase 7) rows.</summary>
    public Func<IReadOnlyList<TrayPanelRow>>? ExtraControlRows { get; set; }
    public Func<IReadOnlyList<TrayPanelRow>>? ExtraPresentingRows { get; set; }

    public TrayPopupController(PerchEngine engine, FeatureHost features, Action<string?> showPage, Action quit, Func<WF.NotifyIcon?> notifyIcon)
    {
        this.engine = engine;
        this.features = features;
        this.showPage = showPage;
        this.quit = quit;
        this.notifyIcon = notifyIcon;
        refreshTimer.Tick += (_, _) => { if (isOpen) RenderCurrent(); };
    }

    public void Toggle()
    {
        if (isOpen)
        {
            Hide();
            return;
        }
        if ((DateTime.UtcNow - lastDeactivatedUtc).TotalMilliseconds < 250) return;
        Show();
    }

    public void Hide()
    {
        refreshTimer.Stop();
        isOpen = false;
        lastRenderSignature = null;
        navigation.Reset();
        if (popup != null && popup.IsVisible)
            popup.Hide();
    }

    private (RectD Anchor, RectD Screen, RectD Work) placedAt;

    // Placed again whenever the size changes: before its first show the window has no height, and a subpage can be taller.
    private void Place()
    {
        if (popup == null) return;
        var height = Math.Max(120, Math.Min(popup.ActualHeight > 0 ? popup.ActualHeight : popup.DesiredSize.Height, popup.MaxHeight));
        var (left, top) = WindowsTrayPlacement.Place(popup.Width, height, placedAt.Anchor, placedAt.Screen, placedAt.Work);
        popup.Left = left;
        popup.Top = top;
    }

    private void Show()
    {
        try
        {
            EnsurePopup();
            navigation.Reset();
            lastRenderSignature = null;
            var (anchorPx, screenPx, workPx) = LocateAnchorAndScreen();
            var dpi = DpiForPoint((int)(anchorPx.X + anchorPx.Width / 2), (int)(anchorPx.Y + anchorPx.Height / 2));
            var scale = dpi / 96.0;

            var workDip = new RectD(workPx.X / scale, workPx.Y / scale, workPx.Width / scale, workPx.Height / scale);
            var screenDip = new RectD(screenPx.X / scale, screenPx.Y / scale, screenPx.Width / scale, screenPx.Height / scale);
            var anchorDip = new RectD(anchorPx.X / scale, anchorPx.Y / scale, anchorPx.Width / scale, anchorPx.Height / scale);

            popup!.SetMaxBodyHeight(workDip.Height * 0.82);
            RenderCurrent();
            popup.UpdateLayout();

            placedAt = (anchorDip, screenDip, workDip);
            Place();

            isOpen = true;
            popup.Show();
            var hwnd = new WindowInteropHelper(popup).Handle;
            if (hwnd != IntPtr.Zero) SetForegroundWindow(hwnd);
            popup.Activate();
            popup.Focus();
            refreshTimer.Start();
        }
        catch (Exception e)
        {
            Log.Error("Tray panel could not be shown", e);
        }
    }

    private void EnsurePopup()
    {
        if (popup != null) return;
        popup = new TrayPopupWindow();
        popup.SizeChanged += (_, _) => Place();
        popup.BackRequested += () =>
        {
            if (navigation.Back()) RenderCurrent();
            else Hide();
        };
        popup.CloseRequested += Hide;
        popup.RowActivated += OnRowActivated;
        popup.Deactivated += (_, _) =>
        {
            lastDeactivatedUtc = DateTime.UtcNow;
            Hide();
        };
    }

    private void OnRowActivated(TrayPanelRow row)
    {
        try
        {
            if (!row.Enabled) return;
            if (row.Kind == TrayPanelRowKind.Page && row.Subpage != null)
            {
                navigation.Open(row.Id);
                RenderCurrent();
                return;
            }
            if (row.ClosesPanel) Hide();
            if (row.StartsAfterClosing)
            {
                var delay = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
                delay.Tick += (_, _) =>
                {
                    delay.Stop();
                    try { row.OnActivate?.Invoke(); }
                    catch (Exception e) { Log.Error("Tray panel action failed: " + row.Id, e); }
                };
                delay.Start();
                return;
            }
            row.OnActivate?.Invoke();
            if (isOpen) RenderCurrent();
        }
        catch (Exception e)
        {
            Log.Error("Tray panel activation failed: " + row.Id, e);
        }
    }

    private void RenderCurrent()
    {
        if (popup == null) return;
        try
        {
            var rootSections = BuildRootSections();
            pageLookup.Clear();
            var recurseSubpages = navigation.Current != null;
            IndexPages(rootSections, recurseSubpages);

            navigation.Reconcile(pageLookup.Keys.ToHashSet());
            var activeId = navigation.Current;
            string? pageTitle = null;
            IReadOnlyList<TrayPanelSection> shownSections = rootSections;
            if (activeId != null && pageLookup.TryGetValue(activeId, out var pageRow) && pageRow.Subpage != null)
            {
                pageTitle = pageRow.Title;
                shownSections = pageRow.Subpage();
            }

            var footer = new[]
            {
                new TrayPanelRow { Id = "settings", Title = "Settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, ShortcutHint = "Ctrl+,", OnActivate = () => showPage(null) },
                new TrayPanelRow { Id = "updates", Title = "Check for Updates…", Icon = SymbolRegular.ArrowSync24, Kind = TrayPanelRowKind.Action, OnActivate = () => (System.Windows.Application.Current as App)?.CheckForUpdates() },
                new TrayPanelRow { Id = "quit", Title = "Quit Perch", Icon = SymbolRegular.Power24, Kind = TrayPanelRowKind.Action, OnActivate = quit },
            };

            var signature = BuildSignature(pageTitle, engine.IsPaused, shownSections, footer);
            if (signature == lastRenderSignature) return;
            lastRenderSignature = signature;

            popup.Render(pageTitle, engine.IsPaused, shownSections, footer);
        }
        catch (Exception e)
        {
            Log.Error("Tray panel render failed", e);
        }
    }

    private static string BuildSignature(string? pageTitle, bool paused, IReadOnlyList<TrayPanelSection> sections, IReadOnlyList<TrayPanelRow> footer)
    {
        var sb = new System.Text.StringBuilder(512);
        sb.Append(pageTitle).Append('|').Append(paused ? '1' : '0');
        void AppendSections(IReadOnlyList<TrayPanelSection> list, char marker)
        {
            foreach (var s in list)
            {
                sb.Append('\n').Append(marker).Append(s.Id).Append('|').Append(s.Title);
                foreach (var r in s.Rows)
                {
                    sb.Append('\u001e').Append(r.Id).Append('|').Append((int)r.Kind).Append('|')
                      .Append(r.Title).Append('|').Append(r.Detail).Append('|').Append(r.ShortcutHint).Append('|')
                      .Append(r.Checked ? '1' : '0').Append(r.Enabled ? '1' : '0').Append(r.Warning ? '1' : '0');
                }
            }
        }
        AppendSections(sections, 'S');
        sb.Append('\n').Append('F');
        foreach (var r in footer)
            sb.Append('\u001e').Append(r.Id).Append('|').Append((int)r.Kind).Append('|').Append(r.Title).Append('|').Append(r.ShortcutHint).Append('|').Append(r.Enabled ? '1' : '0');
        return sb.ToString();
    }

    private void IndexPages(IReadOnlyList<TrayPanelSection> sections, bool recurse)
    {
        foreach (var section in sections)
        {
            foreach (var row in section.Rows)
            {
                if (row.Kind == TrayPanelRowKind.Page && row.Subpage != null)
                {
                    pageLookup[row.Id] = row;
                    if (recurse) IndexPages(row.Subpage(), recurse: true);
                }
            }
        }
    }

    private IReadOnlyList<TrayPanelSection> BuildRootSections()
    {
        var sections = new List<TrayPanelSection>();

        // 1. Devices
        var deviceRows = new List<TrayPanelRow>();
        IReadOnlyList<Perch.Platform.Features.DeviceInfo> devices;
        try { devices = features.Devices(); }
        catch (Exception e) { Log.Warn("Tray panel could not list devices: " + e.Message); devices = Array.Empty<Perch.Platform.Features.DeviceInfo>(); }
        var connected = devices.Where(HomePage.Connected).ToList();
        if (connected.Count == 0)
            deviceRows.Add(new TrayPanelRow { Id = "devices.none", Title = TrayMenuText.NoDevices, Icon = SymbolRegular.Cursor24, Kind = TrayPanelRowKind.Info });
        foreach (var d in connected)
        {
            var home = HomePage.HomeDevice(d);
            var icon = d.Class == Perch.Platform.Features.DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24;
            deviceRows.Add(new TrayPanelRow { Id = "devices." + d.Kind, Title = TrayMenuText.DeviceLine(home.Name, home.Battery, home.Charging), Icon = icon, Kind = TrayPanelRowKind.Info });
        }
        bool optionsPlus = false, assistant = false;
        try
        {
            var names = new List<string>();
            foreach (var p in Process.GetProcesses()) { using (p) { try { names.Add(p.ProcessName); } catch { } } }
            optionsPlus = Perch.Logitech.Core.Conflicts.Detect(names).OptionsPlus;
            assistant = names.Any(TrayMenuText.IsMouseAssistantProcess);
        }
        catch { }
        if (optionsPlus && connected.Any(d => d.Feature == Perch.Logitech.Core.LogitechRegistration.OwnerId))
            deviceRows.Add(new TrayPanelRow { Id = "devices.optionsPlus", Title = TrayMenuText.OptionsPlusWarning, Icon = SymbolRegular.Warning24, Kind = TrayPanelRowKind.Info, Warning = true });
        if (assistant)
            deviceRows.Add(new TrayPanelRow { Id = "devices.quitAssistant", Title = TrayMenuText.QuitMouseAssistant, Icon = SymbolRegular.Warning24, Kind = TrayPanelRowKind.Action, Warning = true, OnActivate = Perch.Windows.Elecom.MouseAssistantControl.Quit });
        foreach (var pending in devices.Where(d => d.Notice != null))
            deviceRows.Add(new TrayPanelRow { Id = "devices.pending." + pending.Kind, Title = TrayMenuText.NewMouseLine(pending.Notice!.Heading), Icon = SymbolRegular.Sparkle24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage(null) });
        sections.Add(new TrayPanelSection("devices", "Devices", deviceRows));

        // 2. Controls
        var controls = new List<TrayPanelRow>
        {
            new() { Id = "enabled", Title = "Enabled", Icon = SymbolRegular.Power24, Kind = TrayPanelRowKind.Toggle, Checked = !engine.IsPaused, ClosesPanel = false, OnActivate = () => engine.IsPaused = !engine.IsPaused },
        };
        controls.Add(new TrayPanelRow { Id = "macShortcuts", Title = "Mac-style shortcuts", Icon = SymbolRegular.Keyboard24, Kind = TrayPanelRowKind.Toggle,
            Checked = Engine.ShortcutTranslation.Settings.Enabled, ClosesPanel = false,
            OnActivate = () => Engine.ShortcutTranslation.Settings = Engine.ShortcutTranslation.Settings with { Enabled = !Engine.ShortcutTranslation.Settings.Enabled } });
        var macroCount = Perch.Macros.Core.MacroStore.Read(engine.Config).Count;
        if (TrayMenuText.OffersStopAllMacros(macroCount))
        {
            controls.Add(new TrayPanelRow
            {
                Id = "macros.stopAll",
                Title = "Stop all macros",
                Icon = SymbolRegular.Stop24,
                Kind = TrayPanelRowKind.Action,
                Enabled = Perch.Macros.MacrosFeature.RunningCount > 0,
                ClosesPanel = false,
                OnActivate = () => { Perch.Macros.MacrosFeature.StopAll(); Perch.Pointer.PointerFeature.Flash("Macros stopped"); },
            });
        }
        var activeScene = Perch.Pointer.PointerFeature.ActiveScene;
        controls.Add(new TrayPanelRow { Id = "scenes", Title = "Scenes", Detail = activeScene.Active ? activeScene.Name : null, Icon = SymbolRegular.Sparkle24, Kind = TrayPanelRowKind.Page, Subpage = BuildScenesSubpage });
        controls.Add(new TrayPanelRow { Id = "workspaces", Title = "Workspaces", Icon = SymbolRegular.Grid24, Kind = TrayPanelRowKind.Page, Subpage = BuildWorkspacesSubpage });
        var pins = Perch.Pointer.PointerFeature.PinnedWindows;
        controls.Add(new TrayPanelRow
        {
            Id = "pin",
            Title = pins.Count > 0 ? "Always On Top: " + Perch.Pointer.PointerFeature.AlwaysOnTopDetail : "Pin the front window on top",
            Icon = SymbolRegular.Pin24,
            Kind = TrayPanelRowKind.Toggle,
            Checked = pins.Count > 0,
            OnActivate = () => Perch.Pointer.PointerFeature.ToggleAlwaysOnTop(),
        });
        if (pins.Count > 1)
            controls.Add(new TrayPanelRow { Id = "pin.unpinAll", Title = $"Unpin all {pins.Count} windows", Icon = SymbolRegular.PinOff24, Kind = TrayPanelRowKind.Action, OnActivate = Perch.Pointer.PointerFeature.UnpinAll });
        controls.Add(new TrayPanelRow { Id = "zoom", Title = "Zoom and Draw", Icon = SymbolRegular.ZoomIn24, Kind = TrayPanelRowKind.Page, Subpage = BuildZoomSubpage });
        var tpShowing = Perch.Pointer.PointerFeature.TeleprompterShowing;
        var tpRunning = Perch.Pointer.PointerFeature.TeleprompterRunning;
        var tpMode = Perch.Pointer.Core.Teleprompter.TeleprompterModeExtensions.Title(Perch.Pointer.PointerFeature.TeleprompterMode);
        controls.Add(new TrayPanelRow
        {
            Id = "teleprompter",
            Title = "Teleprompter",
            Detail = tpShowing ? (tpRunning ? $"Running in {tpMode}" : $"Paused in {tpMode}") : null,
            Icon = SymbolRegular.TextAlignJustifyLow24,
            Kind = TrayPanelRowKind.Page,
            Subpage = BuildTeleprompterSubpage,
        });
        if (ExtraControlRows != null) controls.AddRange(ExtraControlRows());
        sections.Add(new TrayPanelSection("controls", null, controls));

        // 3. Presenting
        var awakeOn = Perch.Pointer.PointerFeature.KeepAwakeOn;
        var presenting = new List<TrayPanelRow>
        {
            new() { Id = "ring", Title = "Cursor ring", Icon = SymbolRegular.Circle24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.CursorRingOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleCursorRing },
            new() { Id = "keystrokes", Title = "Keystrokes", Icon = SymbolRegular.Keyboard24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.KeystrokesOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleKeystrokes },
            new() { Id = "keepAwake", Title = awakeOn ? "Keep Awake: on" : "Keep Awake", Detail = awakeOn ? Perch.Pointer.PointerFeature.KeepAwakeDescription : null, Icon = SymbolRegular.DrinkCoffee24, Kind = TrayPanelRowKind.Page, Subpage = BuildKeepAwakeSubpage },
        };
        if (ExtraPresentingRows != null) presenting.AddRange(ExtraPresentingRows());
        var audioSettings = PointerConfig.Audio(engine.Config);
        if (audioSettings.Enabled && Perch.Pointer.PointerFeature.AudioAvailable)
        {
            var audioMenu = Perch.Pointer.PointerFeature.AudioMenu();
            var defOut = audioMenu.Outputs.FirstOrDefault(r => r.IsDefault)?.Title ?? audioMenu.HiddenDefaultOutput;
            var defIn = audioMenu.Inputs.FirstOrDefault(r => r.IsDefault)?.Title ?? audioMenu.HiddenDefaultInput;
            presenting.Add(new TrayPanelRow { Id = "audio.output", Title = "Output", Detail = defOut, Icon = SymbolRegular.Speaker224, Kind = TrayPanelRowKind.Page, Subpage = () => BuildAudioSubpage(Perch.Pointer.Core.Audio.AudioScope.Output) });
            presenting.Add(new TrayPanelRow { Id = "audio.input", Title = "Input", Detail = defIn, Icon = SymbolRegular.Mic24, Kind = TrayPanelRowKind.Page, Subpage = () => BuildAudioSubpage(Perch.Pointer.Core.Audio.AudioScope.Input) });
        }
        presenting.Add(new TrayPanelRow { Id = "hideDesktop", Title = "Hide Desktop", Icon = SymbolRegular.Desktop24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.DesktopHidden, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleHideDesktop });
        presenting.Add(new TrayPanelRow { Id = "focusDim", Title = "Focus Dim", Icon = SymbolRegular.WeatherMoon24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.FocusDimOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleFocusDim });
        presenting.Add(new TrayPanelRow { Id = "mirror", Title = "Mirror", Icon = SymbolRegular.Camera24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.MirrorOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleMirror });
        var tt = Perch.Pointer.PointerFeature.TalkTimerStatus;
        presenting.Add(new TrayPanelRow { Id = "talkTimer", Title = "Talk Timer", Detail = tt.IsActive ? tt.DisplayText : null, Icon = SymbolRegular.Timer24, Kind = TrayPanelRowKind.Page, Subpage = BuildTalkTimerSubpage });
        var kvm = Perch.Pointer.PointerFeature.DeskKvmStatus;
        var ddcCount = kvm.Monitors.Count(m => m.DdcSupported);
        presenting.Add(new TrayPanelRow { Id = "deskKvm", Title = "Desk KVM", Detail = ddcCount > 0 ? $"{ddcCount} {(ddcCount == 1 ? "monitor" : "monitors")}" : null, Icon = SymbolRegular.DualScreen24, Kind = TrayPanelRowKind.Page, Subpage = BuildDeskKvmSubpage });
        presenting.Add(new TrayPanelRow { Id = "cursorWrap", Title = "Cursor Wrap", Icon = SymbolRegular.ArrowSwap24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.CursorWrapOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleCursorWrap });
        presenting.Add(new TrayPanelRow { Id = "autoHideCursor", Title = "Auto Hide Cursor", Icon = SymbolRegular.EyeOff24, Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.AutoHideCursorOn, ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleAutoHideCursor });
        sections.Add(new TrayPanelSection("presenting", "Presenting", presenting));

        // 4. Advanced
        sections.Add(new TrayPanelSection("more", null, new[]
        {
            new TrayPanelRow { Id = "advanced", Title = "Advanced", Icon = SymbolRegular.Wrench24, Kind = TrayPanelRowKind.Page, Subpage = BuildAdvancedSubpage },
        }));

        return sections;
    }

    private IReadOnlyList<TrayPanelSection> BuildScenesSubpage()
    {
        var active = Perch.Pointer.PointerFeature.ActiveScene;
        var list = Perch.Pointer.PointerFeature.SceneList();
        if (list.Count == 0)
        {
            return new[]
            {
                new TrayPanelSection("scenes.list", null, new[]
                {
                    new TrayPanelRow { Id = "scenes.none", Title = "No scenes yet", Kind = TrayPanelRowKind.Info },
                    new TrayPanelRow { Id = "scenes.create", Title = "Create one in Settings…", Icon = SymbolRegular.Add24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.scenes") },
                }),
            };
        }
        var sections = new List<TrayPanelSection>();
        if (active.Active)
        {
            sections.Add(new TrayPanelSection("scenes.active", null, new[]
            {
                new TrayPanelRow
                {
                    Id = "scenes.exit",
                    Title = $"Exit {active.Name} & restore",
                    Icon = SymbolRegular.ArrowReset24,
                    Kind = TrayPanelRowKind.Action,
                    ClosesPanel = false,
                    OnActivate = () => Perch.Pointer.PointerFeature.DeactivateScene(),
                },
            }));
        }
        var items = list.Select(s =>
        {
            var id = s.Id;
            var icon = Enum.TryParse<SymbolRegular>(Perch.Core.Design.PerchSymbols.Fluent(s.Icon), out var sym) ? sym : SymbolRegular.Sparkle24;
            return new TrayPanelRow
            {
                Id = "scenes.toggle." + id,
                Title = s.Name,
                Icon = icon,
                Kind = TrayPanelRowKind.Toggle,
                Checked = active.Active && string.Equals(active.Id, id, StringComparison.OrdinalIgnoreCase),
                ClosesPanel = false,
                OnActivate = () => Perch.Pointer.PointerFeature.ToggleScene(id),
            };
        }).ToList();
        sections.Add(new TrayPanelSection("scenes.list", null, items));
        sections.Add(new TrayPanelSection("scenes.more", null, new[]
        {
            new TrayPanelRow { Id = "scenes.edit", Title = "Manage scenes…", Icon = SymbolRegular.Edit24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.scenes") },
        }));
        return sections;
    }

    private IReadOnlyList<TrayPanelSection> BuildTalkTimerSubpage()
    {
        var sections = new List<TrayPanelSection>();
        var status = Perch.Pointer.PointerFeature.TalkTimerStatus;
        if (status.IsActive)
        {
            var rows = new List<TrayPanelRow>
            {
                new() { Id = "talkTimer.status", Title = status.DisplayText, Icon = SymbolRegular.Timer24, Kind = TrayPanelRowKind.Info },
            };
            if (status.Phase == Perch.Pointer.Core.TalkTimerPhase.Running)
                rows.Add(new() { Id = "talkTimer.pause", Title = "Pause", Icon = SymbolRegular.Pause24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.PauseTalkTimer() });
            else if (status.Phase == Perch.Pointer.Core.TalkTimerPhase.Paused)
                rows.Add(new() { Id = "talkTimer.resume", Title = "Resume", Icon = SymbolRegular.Play24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.ResumeTalkTimer() });
            rows.Add(new() { Id = "talkTimer.add1", Title = "+1 min", Icon = SymbolRegular.Add24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.AdjustTalkTimer(1) });
            rows.Add(new() { Id = "talkTimer.add5", Title = "+5 min", Icon = SymbolRegular.Add24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.AdjustTalkTimer(5) });
            rows.Add(new() { Id = "talkTimer.sub1", Title = "-1 min", Icon = SymbolRegular.Subtract24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.AdjustTalkTimer(-1) });
            rows.Add(new() { Id = "talkTimer.stop", Title = "Stop", Icon = SymbolRegular.Stop24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.StopTalkTimer() });
            sections.Add(new TrayPanelSection("talkTimer.active", null, rows));
        }
        else
        {
            var defaultMin = Perch.Pointer.PointerFeature.TalkTimerDefaultMinutes;
            var rows = new List<TrayPanelRow>
            {
                new() { Id = "talkTimer.start", Title = $"Start ({defaultMin} min)", Icon = SymbolRegular.Play24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.StartTalkTimer(defaultMin) },
            };
            foreach (var preset in Perch.Pointer.Core.TalkTimerSettings.Presets)
            {
                var m = preset;
                rows.Add(new() { Id = $"talkTimer.preset.{m}", Title = $"{m} min", Icon = SymbolRegular.Timer24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => Perch.Pointer.PointerFeature.StartTalkTimer(m) });
            }
            sections.Add(new TrayPanelSection("talkTimer.presets", "Quick start", rows));
        }
        sections.Add(new TrayPanelSection("talkTimer.more", null, new[]
        {
            new TrayPanelRow { Id = "talkTimer.settings", Title = "Talk Timer settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.talktimer") },
        }));
        return sections;
    }

    private IReadOnlyList<TrayPanelSection> BuildDeskKvmSubpage()
    {
        var sections = new List<TrayPanelSection>();
        var presets = PointerConfig.DeskKvm(engine.Config).Presets;
        if (presets.Count > 0)
        {
            var rows = new List<TrayPanelRow>();
            foreach (var preset in presets)
            {
                var id = preset.Id;
                rows.Add(new TrayPanelRow
                {
                    Id = $"deskKvm.preset.{id}",
                    Title = preset.Name,
                    Detail = preset.Summary(),
                    Icon = SymbolRegular.DualScreen24,
                    Kind = TrayPanelRowKind.Action,
                    ClosesPanel = false,
                    OnActivate = () => _ = Perch.Pointer.PointerFeature.RunDeskKvmPresetAsync(id),
                });
            }
            sections.Add(new TrayPanelSection("deskKvm.presets", "Presets", rows));
        }
        else
        {
            sections.Add(new TrayPanelSection("deskKvm.presets", "Presets", new[]
            {
                new TrayPanelRow { Id = "deskKvm.none", Title = "No presets yet", Icon = SymbolRegular.DualScreen24, Kind = TrayPanelRowKind.Info },
            }));
        }

        var brightnessRows = new[] { 100, 75, 50, 25 }.Select(level =>
        {
            var v = level;
            return new TrayPanelRow
            {
                Id = $"deskKvm.brightness.{v}",
                Title = $"Brightness {v}%",
                Icon = SymbolRegular.WeatherSunny24,
                Kind = TrayPanelRowKind.Action,
                ClosesPanel = false,
                OnActivate = () => _ = Perch.Pointer.PointerFeature.SetDeskKvmBrightnessAsync(v, "all"),
            };
        }).ToList();
        sections.Add(new TrayPanelSection("deskKvm.brightness", "Quick brightness", brightnessRows));

        sections.Add(new TrayPanelSection("deskKvm.more", null, new[]
        {
            new TrayPanelRow { Id = "deskKvm.refresh", Title = "Refresh monitors", Icon = SymbolRegular.ArrowSync24, Kind = TrayPanelRowKind.Action, ClosesPanel = false, OnActivate = () => _ = Perch.Pointer.PointerFeature.RefreshDeskKvmMonitorsAsync() },
            new TrayPanelRow { Id = "deskKvm.settings", Title = "Desk KVM settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.deskkvm") },
        }));
        return sections;
    }

    private IReadOnlyList<TrayPanelSection> BuildWorkspacesSubpage()
    {
        var running = Perch.Pointer.PointerFeature.WorkspaceRunning;
        var list = Perch.Pointer.PointerFeature.WorkspaceList();
        if (list.Count == 0)
        {
            return new[]
            {
                new TrayPanelSection("workspaces.list", null, new[]
                {
                    new TrayPanelRow { Id = "workspaces.none", Title = "No workspaces yet", Kind = TrayPanelRowKind.Info },
                    new TrayPanelRow { Id = "workspaces.create", Title = "Create one in Settings…", Icon = SymbolRegular.Add24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.workspaces") },
                }),
            };
        }
        var runs = list.Select(w =>
        {
            var id = w.Id;
            return new TrayPanelRow
            {
                Id = "workspaces.run." + id,
                Title = w.Name,
                Icon = SymbolRegular.Play24,
                Kind = TrayPanelRowKind.Action,
                Enabled = !running,
                OnActivate = () =>
                {
                    if (Perch.Pointer.PointerFeature.RunWorkspace(id) is { } err)
                        System.Windows.MessageBox.Show(err, "Workspaces", MessageBoxButton.OK, MessageBoxImage.Warning);
                },
            };
        }).ToList();
        return new[]
        {
            new TrayPanelSection("workspaces.list", null, runs),
            new TrayPanelSection("workspaces.more", null, new[]
            {
                new TrayPanelRow { Id = "workspaces.edit", Title = "Edit workspaces…", Icon = SymbolRegular.Edit24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.workspaces") },
            }),
        };
    }

    private IReadOnlyList<TrayPanelSection> BuildAudioSubpage(Perch.Pointer.Core.Audio.AudioScope scope)
    {
        var model = Perch.Pointer.PointerFeature.AudioMenu();
        var items = scope == Perch.Pointer.Core.Audio.AudioScope.Output ? model.Outputs : model.Inputs;
        var hiddenDefault = scope == Perch.Pointer.Core.Audio.AudioScope.Output ? model.HiddenDefaultOutput : model.HiddenDefaultInput;
        var label = scope == Perch.Pointer.Core.Audio.AudioScope.Output ? "output" : "input";

        var deviceRows = new List<TrayPanelRow>();
        if (hiddenDefault != null)
        {
            deviceRows.Add(new TrayPanelRow
            {
                Id = $"audio.{label}.hiddenDefault",
                Title = $"In use (hidden): {hiddenDefault}",
                Icon = scope == Perch.Pointer.Core.Audio.AudioScope.Output ? SymbolRegular.Speaker224 : SymbolRegular.Mic24,
                Kind = TrayPanelRowKind.Info,
            });
        }
        if (items.Count == 0 && hiddenDefault == null)
        {
            deviceRows.Add(new TrayPanelRow
            {
                Id = $"audio.{label}.none",
                Title = scope == Perch.Pointer.Core.Audio.AudioScope.Output ? "No output devices" : "No input devices",
                Kind = TrayPanelRowKind.Info,
            });
        }
        foreach (var item in items)
        {
            var uid = item.Uid;
            deviceRows.Add(new TrayPanelRow
            {
                Id = $"audio.{label}.{uid}",
                Title = item.Title,
                Detail = item.IsMuted ? "Muted" : null,
                Icon = item.IsMuted ? SymbolRegular.SpeakerMute24 : (scope == Perch.Pointer.Core.Audio.AudioScope.Output ? SymbolRegular.Speaker224 : SymbolRegular.Mic24),
                Kind = TrayPanelRowKind.Toggle,
                Checked = item.IsDefault,
                ClosesPanel = false,
                OnActivate = () => Perch.Pointer.PointerFeature.ChooseAudioDefault(uid, scope),
            });
            if (Perch.Pointer.Core.Audio.MuteControlExtensions.CanSilence(item.MuteControl) || item.IsMuted)
            {
                var nextMuted = !item.IsMuted;
                deviceRows.Add(new TrayPanelRow
                {
                    Id = $"audio.{label}.mute.{uid}",
                    Title = nextMuted ? $"Mute {item.Title}" : $"Unmute {item.Title}",
                    Icon = nextMuted ? SymbolRegular.SpeakerMute24 : SymbolRegular.Speaker224,
                    Kind = TrayPanelRowKind.Action,
                    ClosesPanel = false,
                    OnActivate = () => Perch.Pointer.PointerFeature.SetAudioMuted(nextMuted, uid, scope),
                });
            }
        }

        return new[]
        {
            new TrayPanelSection($"audio.{label}.devices", scope == Perch.Pointer.Core.Audio.AudioScope.Output ? "Output devices" : "Input devices", deviceRows),
            new TrayPanelSection($"audio.{label}.settings", null, new[]
            {
                new TrayPanelRow { Id = $"audio.{label}.open", Title = "Audio settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.audio") },
            }),
        };
    }

    private IReadOnlyList<TrayPanelSection> BuildTeleprompterSubpage()
    {
        var tpSettings = PointerConfig.Teleprompter(engine.Config);
        var showing = Perch.Pointer.PointerFeature.TeleprompterShowing;
        var running = Perch.Pointer.PointerFeature.TeleprompterRunning;
        var mode = Perch.Pointer.Core.Teleprompter.TeleprompterModeExtensions.Title(Perch.Pointer.PointerFeature.TeleprompterMode);
        var script = Perch.Pointer.PointerFeature.TeleprompterScriptTitle;
        var showKey = tpSettings.Keys.TryGetValue("show", out var sk) ? MacKeyMap.Describe(sk.KeyCode, sk.Modifiers) : null;
        var playKey = tpSettings.Keys.TryGetValue("playPause", out var pk) ? MacKeyMap.Describe(pk.KeyCode, pk.Modifiers) : null;

        return new[]
        {
            new TrayPanelSection("teleprompter.controls", null, new[]
            {
                new TrayPanelRow { Id = "teleprompter.script", Title = script ?? "No script open", Icon = SymbolRegular.DocumentText24, Kind = TrayPanelRowKind.Info },
                new TrayPanelRow
                {
                    Id = "teleprompter.show",
                    Title = "Show the teleprompter",
                    Icon = SymbolRegular.TextAlignJustifyLow24,
                    Kind = TrayPanelRowKind.Toggle,
                    Checked = showing,
                    ShortcutHint = showKey,
                    ClosesPanel = false,
                    OnActivate = Perch.Pointer.PointerFeature.TeleprompterToggle,
                },
                new TrayPanelRow
                {
                    Id = "teleprompter.play",
                    Title = running ? "Pause the script" : "Play the script",
                    Icon = running ? SymbolRegular.Pause24 : SymbolRegular.Play24,
                    Kind = TrayPanelRowKind.Toggle,
                    Checked = running,
                    Enabled = script != null,
                    ShortcutHint = playKey,
                    ClosesPanel = false,
                    OnActivate = Perch.Pointer.PointerFeature.TeleprompterTogglePlay,
                },
                new TrayPanelRow { Id = "teleprompter.mode", Title = $"Mode: {mode}", Icon = SymbolRegular.Info24, Kind = TrayPanelRowKind.Info },
            }),
            new TrayPanelSection("teleprompter.settings", null, new[]
            {
                new TrayPanelRow { Id = "teleprompter.open", Title = "Teleprompter settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.teleprompter") },
            }),
        };
    }

    private IReadOnlyList<TrayPanelSection> BuildZoomSubpage()
    {
        var settings = PointerConfig.ZoomTools(engine.Config);
        var breakOn = Perch.Pointer.PointerFeature.BreakRunning;
        void Report((bool Ok, string Message) r)
        {
            if (!r.Ok) System.Windows.MessageBox.Show(r.Message, "Zoom and Draw", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
        var rows = new List<TrayPanelRow>
        {
            new()
            {
                Id = "zoom.zoom", Title = "Zoom the screen", Icon = SymbolRegular.ZoomIn24, Kind = TrayPanelRowKind.Toggle,
                Checked = Perch.Pointer.PointerFeature.ZoomShowing,
                ShortcutHint = MacKeyMap.Describe(settings.ZoomKeyCode, settings.ZoomModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ShowZoom()),
            },
            new()
            {
                Id = "zoom.draw", Title = "Draw on the screen", Icon = SymbolRegular.Pen24, Kind = TrayPanelRowKind.Action,
                ShortcutHint = MacKeyMap.Describe(settings.DrawKeyCode, settings.DrawModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ShowDraw()),
            },
            new()
            {
                Id = "zoom.live", Title = "Live draw", Icon = SymbolRegular.Pen24, Kind = TrayPanelRowKind.Toggle,
                Checked = Perch.Pointer.PointerFeature.LiveDrawState != LiveDrawMode.Off,
                ShortcutHint = MacKeyMap.Describe(settings.LiveKeyCode, settings.LiveModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ToggleLiveDraw()),
            },
            new()
            {
                Id = "zoom.through", Title = Perch.Pointer.PointerFeature.LiveDrawState == LiveDrawMode.ClickThrough ? "Live draw: draw again" : "Live draw: click through",
                Icon = SymbolRegular.Pen24, Kind = TrayPanelRowKind.Action,
                ShortcutHint = MacKeyMap.Describe(settings.LiveThroughKeyCode, settings.LiveThroughModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ToggleLiveDrawThrough()),
            },
            new()
            {
                Id = "zoom.cover", Title = "Cover boxes", Icon = SymbolRegular.EyeOff24, Kind = TrayPanelRowKind.Toggle,
                Checked = Perch.Pointer.PointerFeature.CoversOn,
                ShortcutHint = MacKeyMap.Describe(settings.CoverKeyCode, settings.CoverModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ToggleCovers()),
            },
            new()
            {
                Id = "zoom.coverEdit", Title = "Edit cover boxes", Icon = SymbolRegular.EyeOff24, Kind = TrayPanelRowKind.Action,
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ToggleCoverEdit()),
            },
            new()
            {
                Id = "zoom.curtain", Title = "Privacy curtain", Icon = SymbolRegular.EyeOff24, Kind = TrayPanelRowKind.Toggle,
                Checked = Perch.Pointer.PointerFeature.CurtainOn,
                ShortcutHint = MacKeyMap.Describe(settings.CurtainKeyCode, settings.CurtainModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.ToggleCurtain()),
            },
            new()
            {
                Id = "zoom.break", Title = breakOn ? "End the break timer" : $"Start a break ({settings.BreakMinutes} minutes)", Icon = SymbolRegular.Timer24, Kind = TrayPanelRowKind.Toggle,
                Checked = breakOn,
                ShortcutHint = MacKeyMap.Describe(settings.BreakKeyCode, settings.BreakModifiers),
                StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.StartBreak(null, toggle: true)),
            },
        };
        if (!breakOn)
        {
            rows.Add(new TrayPanelRow
            {
                Id = "zoom.breakFor", Title = "Start a break for", Icon = SymbolRegular.Hourglass24, Kind = TrayPanelRowKind.Page,
                Subpage = () => new[]
                {
                    new TrayPanelSection("zoom.breakFor.list", null, TrayMenuText.BreakLengths.Select(m =>
                        new TrayPanelRow
                        {
                            Id = "zoom.breakFor." + m, Title = TrayMenuText.BreakLengthTitle(m), Kind = TrayPanelRowKind.Action,
                            StartsAfterClosing = true, OnActivate = () => Report(Perch.Pointer.PointerFeature.StartBreak(m, toggle: false)),
                        }).ToList()),
                },
            });
        }
        return new[]
        {
            new TrayPanelSection("zoom.tools", null, rows),
            new TrayPanelSection("zoom.settings", null, new[]
            {
                new TrayPanelRow { Id = "zoom.open", Title = "Settings…", Icon = SymbolRegular.Settings24, Kind = TrayPanelRowKind.Action, OnActivate = () => showPage("pointer.shared.zoomdraw") },
            }),
        };
    }

    private IReadOnlyList<TrayPanelSection> BuildKeepAwakeSubpage()
    {
        var awakeOn = Perch.Pointer.PointerFeature.KeepAwakeOn;
        var durations = KeepAwakeSettings.DurationChoices.Select(m =>
            new TrayPanelRow
            {
                Id = "keepAwake.for." + m, Title = KeepAwakeSettings.Title(m), Kind = TrayPanelRowKind.Action,
                OnActivate = () => Perch.Pointer.PointerFeature.KeepAwakeFor(m),
            }).ToList();

        var last = new List<TrayPanelRow>
        {
            new()
            {
                Id = "keepAwake.displaySleep", Title = "Let the display sleep", Icon = SymbolRegular.Desktop24,
                Kind = TrayPanelRowKind.Toggle, Checked = Perch.Pointer.PointerFeature.KeepAwakeDisplaySleep,
                ClosesPanel = false, OnActivate = Perch.Pointer.PointerFeature.ToggleKeepAwakeDisplaySleep,
            },
        };
        if (awakeOn)
            last.Add(new TrayPanelRow { Id = "keepAwake.status", Title = Perch.Pointer.PointerFeature.KeepAwakeDescription, Icon = SymbolRegular.Clock24, Kind = TrayPanelRowKind.Info });
        last.Add(new TrayPanelRow
        {
            Id = "keepAwake.toggle",
            Title = awakeOn ? "Turn off" : "Until turned off",
            Icon = awakeOn ? SymbolRegular.Stop24 : SymbolRegular.DrinkCoffee24,
            Kind = TrayPanelRowKind.Action,
            OnActivate = () => { if (awakeOn) Perch.Pointer.PointerFeature.KeepAwakeOff(); else Perch.Pointer.PointerFeature.KeepAwakeFor(null); },
        });

        return new[]
        {
            new TrayPanelSection("keepAwake.durations", "Keep the PC awake for", durations),
            new TrayPanelSection("keepAwake.other", null, new[]
            {
                new TrayPanelRow { Id = "keepAwake.until", Title = "Until a time…", Icon = SymbolRegular.Calendar24, Kind = TrayPanelRowKind.Action, OnActivate = AskKeepAwakeUntil },
                new TrayPanelRow { Id = "keepAwake.whileOpen", Title = "While an app is open", Icon = SymbolRegular.AppGeneric24, Kind = TrayPanelRowKind.Page, Subpage = BuildKeepAwakeAppsSubpage },
            }),
            new TrayPanelSection("keepAwake.more", null, last),
        };
    }

    private IReadOnlyList<TrayPanelSection> BuildKeepAwakeAppsSubpage()
    {
        var apps = Perch.Pointer.PointerFeature.KeepAwakeApps().GroupBy(a => a.Name).Select(g => g.First()).ToList();
        if (apps.Count == 0)
        {
            return new[]
            {
                new TrayPanelSection("keepAwake.apps", "Open apps", new[]
                {
                    new TrayPanelRow { Id = "keepAwake.apps.none", Title = "No apps with a window", Kind = TrayPanelRowKind.Info },
                }),
            };
        }
        var rows = apps.Select(a =>
        {
            var pid = a.Pid;
            return new TrayPanelRow
            {
                Id = "keepAwake.whileOpen." + pid,
                Title = a.Name,
                Detail = a.Title,
                Icon = SymbolRegular.AppGeneric24,
                Kind = TrayPanelRowKind.Action,
                OnActivate = () =>
                {
                    if (Perch.Pointer.PointerFeature.KeepAwakeWhile(pid) is { } err)
                        System.Windows.MessageBox.Show(err, "Keep Awake", MessageBoxButton.OK, MessageBoxImage.Warning);
                },
            };
        }).ToList();
        return new[] { new TrayPanelSection("keepAwake.apps", "Open apps", rows) };
    }

    private IReadOnlyList<TrayPanelSection> BuildAdvancedSubpage()
    {
        var status = new List<TrayPanelRow>
        {
            new() { Id = "adv.hooks", Title = engine.HooksInstalled ? "Input hooks: running" : "Input hooks: not installed", Kind = TrayPanelRowKind.Info, Warning = !engine.HooksInstalled },
            new() { Id = "adv.elecom", Title = engine.ElecomStatus, Kind = TrayPanelRowKind.Info },
            new() { Id = "adv.app", Title = "In front: " + (engine.CurrentApp ?? "unknown"), Kind = TrayPanelRowKind.Info },
        };
        var actions = new List<TrayPanelRow>
        {
            new() { Id = "adv.resetElecom", Title = "Reset ELECOM driver", Icon = SymbolRegular.ArrowReset24, Kind = TrayPanelRowKind.Action, OnActivate = engine.ResetElecom },
            new() { Id = "adv.openConfig", Title = "Open config file", Icon = SymbolRegular.DocumentText24, Kind = TrayPanelRowKind.Action, OnActivate = () => OpenFile(engine.ConfigPath) },
            new()
            {
                Id = "adv.reloadConfig", Title = "Reload config", Icon = SymbolRegular.ArrowSync24, Kind = TrayPanelRowKind.Action, ClosesPanel = false,
                OnActivate = () =>
                {
                    try { engine.UpdateConfig(Perch.Core.Config.ConfigStore.Decode(File.ReadAllText(engine.ConfigPath)), save: false); }
                    catch (Exception e) { System.Windows.MessageBox.Show("Could not read the file: " + e.Message, "Perch"); }
                },
            },
            new() { Id = "adv.openLogs", Title = "Open logs folder", Icon = SymbolRegular.Folder24, Kind = TrayPanelRowKind.Action, OnActivate = () => OpenFolder(Paths.LogDir) },
        };
        return new[]
        {
            new TrayPanelSection("adv.status", "Status", status),
            new TrayPanelSection("adv.files", null, actions),
        };
    }

    private static void AskKeepAwakeUntil()
    {
        var dialog = new Window
        {
            Style = null,      // the theme style would crash a plain window as it is shown
            Title = "Keep Awake until",
            Width = 380,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            ResizeMode = ResizeMode.NoResize,
            Topmost = true,
            ShowInTaskbar = false,
        };
        dialog.SetResourceReference(System.Windows.Controls.Control.BackgroundProperty, PerchTheme.MatSurfaceContainer);
        dialog.SetResourceReference(System.Windows.Documents.TextElement.FontFamilyProperty, PerchTheme.FontFamilyKey);

        var root = new StackPanel { Margin = new Thickness(20) };
        var heading = new TextBlock { Text = "Keep the PC awake until", FontSize = 18, FontWeight = FontWeights.SemiBold };
        heading.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
        var hint = new TextBlock { Text = "Enter a time such as 5pm or 17:30.", FontSize = 13, Margin = new Thickness(0, 6, 0, 12) };
        hint.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        var input = new System.Windows.Controls.TextBox { Padding = new Thickness(10, 6, 10, 6), FontSize = 14 };
        var errorText = new TextBlock { FontSize = 12, Margin = new Thickness(0, 6, 0, 0), Visibility = Visibility.Collapsed };
        errorText.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatError);

        void Submit()
        {
            if (Perch.Pointer.PointerFeature.KeepAwakeUntil(input.Text) is { } err)
            {
                errorText.Text = err;
                errorText.Visibility = Visibility.Visible;
                return;
            }
            dialog.DialogResult = true;
            dialog.Close();
        }

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 16, 0, 0) };
        var cancel = new MaterialButton("Cancel", () => dialog.Close(), MaterialButtonStyle.Text, MaterialButtonSize.ExtraSmall) { Margin = new Thickness(0, 0, 8, 0) };
        var ok = new MaterialButton("Keep awake", Submit, MaterialButtonStyle.Filled, MaterialButtonSize.ExtraSmall);
        buttons.Children.Add(cancel);
        buttons.Children.Add(ok);

        input.KeyDown += (_, e) =>
        {
            if (e.Key == System.Windows.Input.Key.Enter) { Submit(); e.Handled = true; }
            else if (e.Key == System.Windows.Input.Key.Escape) { dialog.Close(); e.Handled = true; }
        };

        root.Children.Add(heading);
        root.Children.Add(hint);
        root.Children.Add(input);
        root.Children.Add(errorText);
        root.Children.Add(buttons);
        dialog.Content = root;
        dialog.Loaded += (_, _) => input.Focus();
        dialog.ShowDialog();
    }

    private static void OpenFile(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }

    private static void OpenFolder(string path)
    {
        try { Directory.CreateDirectory(path); Process.Start(new ProcessStartInfo("explorer.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }

    // ---------------------------------------------------------------- Win32 placement helpers

    private (RectD Anchor, RectD Screen, RectD Work) LocateAnchorAndScreen()
    {
        var anchor = TryGetNotifyIconRect(notifyIcon());
        if (anchor == null)
        {
            var pt = WF.Control.MousePosition;
            anchor = new RectD(pt.X - 12, pt.Y - 12, 24, 24);
        }
        var center = new System.Drawing.Point((int)(anchor.X + anchor.Width / 2), (int)(anchor.Y + anchor.Height / 2));
        var screen = WF.Screen.FromPoint(center);
        var bounds = new RectD(screen.Bounds.X, screen.Bounds.Y, screen.Bounds.Width, screen.Bounds.Height);
        var work = new RectD(screen.WorkingArea.X, screen.WorkingArea.Y, screen.WorkingArea.Width, screen.WorkingArea.Height);
        return (anchor, bounds, work);
    }

    private static RectD? TryGetNotifyIconRect(WF.NotifyIcon? icon)
    {
        if (icon == null) return null;
        try
        {
            var flags = BindingFlags.Instance | BindingFlags.NonPublic;
            var t = typeof(WF.NotifyIcon);
            var windowField = t.GetField("_window", flags) ?? t.GetField("window", flags);
            var idField = t.GetField("_id", flags) ?? t.GetField("id", flags);
            if (windowField?.GetValue(icon) is WF.NativeWindow nw && idField?.GetValue(icon) is int id)
            {
                var nii = new NOTIFYICONIDENTIFIER
                {
                    cbSize = (uint)Marshal.SizeOf<NOTIFYICONIDENTIFIER>(),
                    hWnd = nw.Handle,
                    uID = (uint)id,
                };
                if (Shell_NotifyIconGetRect(ref nii, out var r) == 0 && r.Right > r.Left && r.Bottom > r.Top)
                    return new RectD(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);
            }
        }
        catch { }
        return null;
    }

    private static double DpiForPoint(int x, int y)
    {
        try
        {
            var hMon = MonitorFromPoint(new POINT { X = x, Y = y }, 2 /* MONITOR_DEFAULTTONEAREST */);
            if (hMon != IntPtr.Zero && GetDpiForMonitor(hMon, 0 /* MDT_EFFECTIVE_DPI */, out var dpiX, out _) == 0 && dpiX > 0)
                return dpiX;
        }
        catch { }
        return 96.0;
    }

    public void Dispose()
    {
        refreshTimer.Stop();
        if (popup != null)
        {
            popup.Close();
            popup = null;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct NOTIFYICONIDENTIFIER
    {
        public uint cbSize;
        public IntPtr hWnd;
        public uint uID;
        public Guid guidItem;
    }

    [DllImport("shell32.dll")]
    private static extern int Shell_NotifyIconGetRect(ref NOTIFYICONIDENTIFIER identifier, out RECT iconLocation);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);
}
