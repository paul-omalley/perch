using System.Windows;
using System.Windows.Threading;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Trigger = Perch.Core.Config.Trigger;

namespace Perch.Logitech;

/// <summary>
/// The controls of one Logitech model, and which of them Perch has taken over. A control is only taken over while it has a binding
/// that does something here; everything else is left as the device has it. Each row can also be given an action directly (the
/// Buttons page does the same job, with the full picker, once it lists Logitech controls).
/// </summary>
internal sealed class LogitechControlsPage : LogitechPageBase
{
    private sealed record Choice(string Label, string? CatalogId, int? Waveform, bool Custom = false);

    private static readonly Lazy<IReadOnlyList<Choice>> choices = new(BuildChoices);
    private readonly string kind;
    private DispatcherTimer? settle;

    public LogitechControlsPage(LogitechService svc, IPerchHost host, string kind) : base(svc, host) { this.kind = kind; }

    public override string Id => "logitech.controls." + kind;
    public override string Title => "Controls";
    public override SymbolRegular Icon => SymbolRegular.Cursor24;
    public override int Order => 40;
    public override string? Subtitle => "Which buttons Perch takes over";
    protected override string HeaderTitle => DeviceKinds.Title(kind);
    protected override string? HeaderSubtitle => "Controls Perch can take over";

    protected override string Signature()
    {
        var state = Svc.StateFor(kind);
        return state == null ? "none" : $"{state.Controls.Count}";
    }

    private static IReadOnlyList<Choice> BuildChoices()
    {
        var list = new List<Choice> { new("Not assigned (normal behaviour)", null, null) };
        foreach (var entry in ActionCatalog.Entries)
        {
            var spec = ActionCatalog.SpecFor(entry.Id);
            if (spec == null || !ActionPlanner.IsRunnable(spec)) continue;
            list.Add(new Choice($"{ActionCatalog.CategoryTitle(entry.Category)}: {entry.Title}", entry.Id, null));
        }
        foreach (var p in HapticPattern.All) list.Add(new Choice($"Haptic pulse: {p.Title} ({p.Id})", null, p.Id));
        return list;
    }

    protected override IEnumerable<UIElement> BuildBody(PageContext ctx)
    {
        var body = new List<UIElement>();
        body.AddRange(ConflictNotices(kind));
        var state = Svc.StateFor(kind);
        if (state == null) body.Add(Ui.Notice(NotFoundText() + " The list below is what this model normally offers.", StatusTone.Info));
        if (Models.UsesStandardButtons(kind))
            body.Add(Ui.Notice("These are ordinary mouse buttons. Windows does not let any program read them from the mouse itself, so Perch handles them through the Buttons page like any other mouse. To make the mouse do it on its own, even with Perch closed, save them to the mouse from the Settings page.", StatusTone.Info));

        var entries = LogitechControls.For(kind);
        var rows = new List<UIElement>();
        foreach (var e in entries) rows.Add(Row(e.Trigger, e.Name + (e.Placed || !e.IsHidpp ? "" : " (not marked on the picture)"), Detail(e, state)));
        if (rows.Count > 0) body.Add(Ui.Section("Controls", "A control is taken over only while it has an action here, so a button with no action keeps doing what the device does by itself.", rows.ToArray()));

        // Anything else the device says it can hand over: the whole list for a model Perch has no layout for.
        if (state != null)
        {
            var known = entries.Where(x => x.IsHidpp).Select(x => x.Value).ToHashSet();
            var others = state.Controls.Values.Where(c => c.Divertable && !known.Contains(c.Cid) && !LogitechControls.IsThumbStep(c.Cid)).OrderBy(c => c.Cid).ToList();
            if (others.Count > 0)
            {
                var otherRows = others.Select(c => Row(new Trigger(Trigger.Control, c.Cid), LogitechControls.NameOf(c.Cid, kind),
                    $"CID 0x{c.Cid:X4} · {(state.Applied.ContainsKey(c.Cid) ? "taken over by Perch" : "left alone")}")).ToArray();
                body.Add(Ui.Section("Other controls this device reports", "These are not part of Perch's layout for this model, but the device allows them to be taken over.", otherRows));
            }
        }
        if (entries.Count == 0 && state == null) body.Add(Ui.Notice("Perch has no list of controls for this device until it is connected.", StatusTone.Info));
        return body;
    }

    private static string Detail(ControlEntry e, DeviceState? state)
    {
        if (!e.IsHidpp) return $"Mouse button {e.Value + 1} · handled through the Buttons page";
        var head = LogitechControls.IsThumbStep(e.Value) ? "Thumb wheel step" : $"CID 0x{e.Value:X4}";
        if (state == null) return head;
        if (LogitechControls.IsThumbStep(e.Value))
            return $"{head} · " + (!state.Status.HasThumbWheel ? "no thumb wheel on this device" : state.ThumbDiverted ? "taken over by Perch" : "left alone");
        if (!state.Controls.TryGetValue(e.Value, out var info)) return $"{head} · this device does not report it";
        if (!info.Divertable) return $"{head} · the device keeps this one to itself";
        return $"{head} · " + (state.Applied.ContainsKey(e.Value) ? "taken over by Perch" : "left alone");
    }

    private UIElement Row(Trigger trigger, string name, string detail)
    {
        var scope = new BindingScope(kind);
        var current = Host.Config.OwnBindings(scope).FirstOrDefault(b => b.Trigger == trigger)?.Action;
        var list = choices.Value.ToList();
        var selected = 0;
        if (current != null)
        {
            var match = current.Kind == ActionKinds.Haptic
                ? list.FindIndex(c => c.Waveform == (current.Waveform ?? HapticPattern.DefaultId))
                : list.FindIndex(c => c.CatalogId != null && c.CatalogId == current.Preset);
            if (match >= 0) selected = match;
            else { list.Add(new Choice("Set on the Buttons page: " + ActionCatalog.Title(current), null, null, Custom: true)); selected = list.Count - 1; }
        }
        return Ui.ComboRow(name, detail, list, selected, c => c.Label, c => Assign(trigger, name, c), 300);
    }

    private void Assign(Trigger trigger, string name, Choice choice)
    {
        try
        {
            if (choice.Custom) return;
            var clone = ConfigStore.Decode(ConfigStore.Encode(Host.Config));
            var scope = new BindingScope(kind);
            var own = clone.OwnBindings(scope).ToList();
            var before = own.FirstOrDefault(b => b.Trigger == trigger);
            own.RemoveAll(b => b.Trigger == trigger);
            ActionSpec? spec = null;
            if (choice.Waveform is { } wave) spec = new ActionSpec(ActionKinds.Haptic) { Waveform = wave, Preset = "haptic" };
            else if (choice.CatalogId != null) spec = ActionCatalog.SpecFor(choice.CatalogId);
            if (spec != null) own.Add(new ButtonBinding(trigger, spec));
            if (spec == null && before == null) return;
            clone.SetOwnBindings(own, scope);
            Host.UpdateConfig(clone);
            Log.Info($"logitech: {DeviceKinds.Title(kind)}: {name} -> {(spec == null ? "not assigned" : ActionCatalog.Title(spec))}");
            // The takeover happens a moment after the config changes: show it once it has.
            settle ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1200) };
            settle.Tick -= OnSettle;
            settle.Tick += OnSettle;
            settle.Stop(); settle.Start();
        }
        catch (Exception e) { Log.Error("logitech: assigning an action failed", e); }
    }

    private void OnSettle(object? sender, EventArgs e)
    {
        settle?.Stop();
        Fill();
    }

    protected override void Flush() => settle?.Stop();
}
