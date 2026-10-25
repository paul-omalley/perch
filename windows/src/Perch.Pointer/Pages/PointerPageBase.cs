using System.Windows;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;

namespace Perch.Pointer.Pages;

/// <summary>
/// What the pointer feature's two device pages share: building without ever throwing, and editing the config the safe way (a copy of
/// the live config, only this feature's fields changed, and saved after a short pause so dragging a slider does not write the file
/// on every step).
/// </summary>
internal abstract class PointerPageBase : PerchPage
{
    private readonly List<Action<AppConfig>> pending = new();
    private DispatcherTimer? commitTimer;

    protected PageContext Ctx { get; private set; } = null!;
    protected IPerchHost Host => Ctx.Host;
    /// <summary>The device kind of the mouse the page is for.</summary>
    protected string Device => Ctx.Device?.Kind ?? "";
    protected string DeviceTitle => Ctx.Device?.Title ?? "this mouse";

    /// <summary>True for a page of the settings every mouse starts from (it is about no one device).</summary>
    protected virtual bool IsShared => false;

    /// <summary>Which settings the page edits: a mouse's own (its device kind), or null for the shared ones.</summary>
    protected string? Scope => IsShared ? null : Device;

    protected abstract IEnumerable<UIElement> Body();

    /// <summary>How wide the page's column of rows is (the form column, centred). A page with wide content says so.</summary>
    protected virtual double Column => Ui.FormColumn;

    /// <summary>
    /// A live preview to dock at the foot of the page (the thing the settings above it change, drawn small), set by <see cref="Body"/> while the page is
    /// built. Null for none. <see cref="DockCaption"/> says what it shows.
    /// </summary>
    protected FrameworkElement? Dock { get; set; }
    /// <summary>A dock the page fills and empties itself (a preview that belongs to only one part of the page). Wins over <see cref="Dock"/>.</summary>
    protected PreviewDockHost? DockHost { get; set; }
    protected virtual string DockCaption => Title;
    protected virtual double DockHeight => 150;

    /// <summary>The title shown on the page: the page's own title without the "(all devices)" tail the sidebar uses to tell the shared pages apart.</summary>
    protected virtual string HeaderTitle => Title.Replace(" (all devices)", "");

    public sealed override FrameworkElement Build(PageContext ctx)
    {
        Ctx = ctx;
        Dock = null; DockHost = null;
        try
        {
            if (ctx.Device == null && !IsShared) return Ui.ScrollPage(Ui.PageHeader(Title), Ui.Notice("Choose a mouse on Home to see its pointer settings.", StatusTone.Info));
            var page = Ui.ScrollPage(Column, Ui.PageHeader(HeaderTitle, Subtitle ?? ctx.Device?.Title ?? "Shared by every mouse until one is given its own"), Body().ToArray());
            if (DockHost != null) return PreviewDock.Wrap(page, DockHost);
            return Dock == null ? page : PreviewDock.Wrap(page, Dock, DockCaption, DockHeight);
        }
        catch (Exception e)
        {
            Log.Error($"Pointer page '{Id}' failed to build", e);
            // An element kept between builds ("already the logical child of another element") is a bug the shell can recover from (it asks for fresh page objects
            // and builds once more) and the self-test must see. Showing the notice here would hide it from both.
            if (e is InvalidOperationException) throw;
            return Ui.ScrollPage(Ui.PageHeader(Title), Ui.Notice("This page could not be shown: " + e.Message, StatusTone.Bad));
        }
    }

    public override void Closed() => CommitNow();

    /// <summary>Queue a change to the config. It is applied to a fresh copy of the live config and saved shortly after the last change.</summary>
    protected void Edit(Action<AppConfig> change)
    {
        pending.Add(change);
        commitTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(350) };
        commitTimer.Tick -= OnCommitTimer;
        commitTimer.Tick += OnCommitTimer;
        commitTimer.Stop();
        commitTimer.Start();
    }

    private void OnCommitTimer(object? sender, EventArgs e) => CommitNow();

    /// <summary>When this page last saved its own edits, so a change it made itself is not mistaken for one made elsewhere.</summary>
    protected long LastCommitTick { get; private set; }
    protected bool HasPendingEdits => pending.Count > 0;

    protected void CommitNow()
    {
        commitTimer?.Stop();
        if (pending.Count == 0) return;
        var changes = pending.ToList();
        pending.Clear();
        try
        {
            var copy = PointerConfig.Copy(Host.Config);
            foreach (var change in changes) change(copy);
            LastCommitTick = Environment.TickCount64;
            Host.UpdateConfig(copy);
            LastCommitTick = Environment.TickCount64;
        }
        catch (Exception e) { Log.Error("Could not save the pointer settings", e); }
    }

    /// <summary>Says whether this mouse has settings of its own or uses the shared ones, with a way back to the shared ones.</summary>
    protected UIElement OwnSettingsBanner()
    {
        CommitNow();
        if (IsShared) return Ui.Notice("These are the shared settings. Every mouse uses them until you change something on its own page, and then it gets its own copy.", StatusTone.Info);
        if (PointerConfig.HasOwnSettings(Host.Config, Device))
        {
            var button = Ui.ButtonFor("Use the shared settings", () =>
            {
                Edit(c => PointerConfig.ClearOwnSettings(c, Device));
                CommitNow();
                Ctx.Navigate(Id);
            });
            return Ui.Section(null, null, Ui.Row($"These settings are just for the {DeviceTitle}.", "Everything on this page except smooth scrolling and wheel direction, which are always per mouse.", button));
        }
        return Ui.Notice($"The {DeviceTitle} is using the settings shared by your mice. Change anything here and it gets its own copy.", StatusTone.Info);
    }
}
