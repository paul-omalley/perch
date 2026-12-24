using Perch.Core.Config;
using Perch.Keyboards.Core;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Perch.Windows.Engine;
using Perch.Windows.Pages;

namespace Perch.Windows.Shell;

/// <summary>Puts the cheat sheet together from what is running: the front app, the connected mice and the keyboards. It changes nothing.</summary>
internal static class CheatSheetGather
{
    public static CheatSheetContent Gather(PerchEngine engine, FeatureHost features)
    {
        var config = engine.Config;
        var app = engine.CurrentApp;
        if (string.IsNullOrEmpty(app) || app == AppProfiles.Unknown) app = null;
        var devices = features.AllDevices()
            .Where(d => d.Class != Perch.Platform.Features.DeviceClass.Keyboard && d.Kind != "trackpad" && (d.Tone == Perch.Platform.Features.StatusTone.Good || d.Status == "Connected"))
            .GroupBy(d => d.Kind).Select(g => g.First())
            .Select(d => new CheatSheetDevice(d.Kind, d.Title, ControlCatalog.For(d.Kind)))
            .ToList();
        var sections = CheatSheet.Sections(config, app, devices,
            a => Perch.Macros.MacroCatalog.IsMacro(a) ? Perch.Macros.MacroCatalog.Title(config, a) : ActionPickerWindow.Describe(a));
        return new CheatSheetContent(app == null ? null : AppProfiles.NameOf(config, app), sections, Boards());
    }

    private static List<CheatSheetBoard> Boards()
    {
        var boards = new List<CheatSheetBoard>();
        if (KeyboardSync.Source is not { } source) return boards;
        foreach (var kind in source.Connected())
        {
            if (source.CurrentState(kind) is not { Layers: > 0 } state)
            {
                source.ReadNow(kind);      // reading writes nothing; the sheet shows it the next time
                boards.Add(new(source.TitleOf(kind), Array.Empty<CheatSheetLayer>(), "Not read yet. If this stays, open the keyboard's page to see why."));
                continue;
            }
            var keys = source.LayoutOf(kind).Select(k => new CheatSheetKeyPlace(k.X, k.Y, k.W, k.H, k.Row, k.Col, k.R, k.Rx, k.Ry)).ToList();
            var layers = CheatSheet.Layers(state.Layers, keys, (l, r, c) => source.CapOf(kind, l, r, c));
            boards.Add(new(source.TitleOf(kind), layers, null));
        }
        return boards;
    }
}
