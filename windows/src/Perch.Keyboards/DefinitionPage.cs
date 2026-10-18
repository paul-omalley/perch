using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;

namespace Perch.Keyboards;

/// <summary>
/// A VIA keyboard that is plugged in but has no definition yet, so Perch cannot draw or read its keys. The person can load the definition file their keyboard's maker
/// publishes (the JSON its own configurator loads), or ask Perch to look in VIA's public list and, for a Keychron, in Keychron's firmware files.
/// </summary>
internal sealed class DefinitionPage : PerchPage
{
    private readonly KeyboardsFeature feature;
    private readonly HidInfo info;
    private readonly string title;
    private CancellationTokenSource? search;
    private string? message;
    private StatusTone tone = StatusTone.Info;
    private bool busy;
    private ContentControl? holder;
    private PageContext? context;

    public DefinitionPage(KeyboardsFeature feature, HidInfo info, string title) { this.feature = feature; this.info = info; this.title = title; }

    public override string Id => "keyboards.definition";
    public override string Title => "Key layout";
    public override SymbolRegular Icon => SymbolRegular.Keyboard24;
    public override int Order => 20;
    public override string? Subtitle => "Perch needs this keyboard's key layout.";

    public override FrameworkElement Build(PageContext ctx)
    {
        context = ctx;
        holder = new ContentControl();
        holder.Content = Render();
        return holder;
    }

    public override void Closed()
    {
        search?.Cancel();
        search = null;
        holder = null;
    }

    private void Redraw() { if (holder != null) holder.Content = Render(); }

    private FrameworkElement Render()
    {
        var parts = new List<UIElement>();
        parts.Add(Ui.Notice($"{title} ({info.Id}) speaks VIA, so Perch can read and change its keys, macros and lighting once it has the keyboard's definition: the file its own configurator loads. "
                            + "Perch has not changed anything on the keyboard.", StatusTone.Info));
        if (message != null) parts.Add(Ui.Notice(message, tone));
        if (busy)
        {
            var (element, _) = Working("Looking in VIA's public list...", indeterminate: true);
            parts.Add(element);
        }
        var load = Ui.ButtonFor("Load a definition file...", LoadFile, SymbolRegular.Folder24, accent: true);
        var find = Ui.ButtonFor("Look it up online", Find, SymbolRegular.ArrowSync24);
        find.IsEnabled = !busy;
        var folder = Ui.ButtonFor("Open the definitions folder", OpenFolder, SymbolRegular.Folder24);
        parts.Add(Ui.Section("Get the key layout", "Choose the keyboard's definition file (a .json from its maker's site, or from VIA's keyboards list). Perch keeps a copy.",
            Ui.Row("A file you have", $"Saved as {ViaDefinitionImport.FileKey(info.Vid, info.Pid)}.json in Perch's folder.", load),
            Ui.Row("Look it up online", "Searches VIA's public list and, for a Keychron, Keychron's firmware files. It only reads public files, and only when you press this.", find),
            Ui.Row("Or drop the file in yourself", "Save it as " + ViaDefinitionImport.FileKey(info.Vid, info.Pid) + ".json in the folder, then unplug and replug the keyboard.", folder)));
        return Ui.ScrollPage(Ui.PageHeader(title, "Key layout needed"), parts.ToArray());
    }

    private string Folder() => KeyboardDefinitions.UserFolder(context!.Host.DataDir);

    private void OpenFolder()
    {
        try { Directory.CreateDirectory(Folder()); OpenLink(Folder()); }
        catch (Exception e) { Say("Could not open the folder: " + e.Message, StatusTone.Bad); }
    }

    private void Say(string text, StatusTone t) { message = text; tone = t; Redraw(); }

    private void LoadFile()
    {
        var dialog = new OpenFileDialog { Filter = "VIA definition (*.json)|*.json|All files (*.*)|*.*", Title = "Choose the keyboard's definition" };
        if (dialog.ShowDialog() != true) return;
        try { Keep(File.ReadAllBytes(dialog.FileName)); }
        catch (Exception e) { Say("Could not read that file: " + e.Message, StatusTone.Bad); }
    }

    private void Keep(byte[] json)
    {
        try
        {
            var confirmed = false;
            if (DefinitionLocator.IsUnidentified(json))
            {
                // A file that does not say which keyboard it is for cannot be checked, so the person has to say it is the right one.
                if (!Confirm("This definition does not say which keyboard it is for",
                        $"It has no USB ids, so Perch cannot check it belongs to {title} ({info.Id}). Only use it if you are sure it is this keyboard's file; "
                        + "a wrong one would show and write the wrong keys.", "Use it")) { Say("Nothing was saved.", StatusTone.Info); return; }
                confirmed = true;
            }
            KeyboardDefinitions.Install(context!.Host.DataDir, json, info.Vid, info.Pid, confirmed);
            Say("Saved. The keyboard's pages are ready.", StatusTone.Good);
            feature.DefinitionAdded(info.Vid, info.Pid);
            // The sidebar is rebuilt for the new keyboard first; then this goes to its Keys page.
            var go = context.Navigate;
            Application.Current?.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background, () =>
            {
                try { go("keyboards.keys"); } catch (Exception e) { Log.Warn("Could not open the Keys page: " + e.Message); }
            });
        }
        catch (InvalidDataException e) { Say(e.Message, StatusTone.Bad); }
        catch (Exception e) { Say("Could not save the definition: " + e.Message, StatusTone.Bad); }
    }

    private async void Find()
    {
        if (busy) return;
        busy = true; message = null;
        search = new CancellationTokenSource();
        var token = search.Token;
        Redraw();
        try
        {
            var data = await DefinitionFinder.FindAsync(title, info.Manufacturer?.Trim() ?? "", info.Vid, info.Pid, token);
            busy = false;
            Keep(data);
        }
        catch (OperationCanceledException) { busy = false; }
        catch (DefinitionFinder.NotFound e) { busy = false; Say(e.Message, StatusTone.Warning); }
        catch (Exception e)
        {
            busy = false;
            Log.Warn("Looking up a keyboard definition failed: " + e.Message);
            Say("Could not look it up (" + e.Message + "). Check the internet connection, or load the file instead.", StatusTone.Bad);
        }
    }
}
