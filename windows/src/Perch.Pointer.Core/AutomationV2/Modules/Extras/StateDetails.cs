using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The additive members of <c>GET /v2/state</c> from phase 9 (docs/cli-api-v2.md section 9.1): <c>details</c> (what each presenting tool is set to, only what this platform can say) and <c>firstRun</c>.
/// Pure: the app hands over the config and the few live facts. The Stream Deck plugin ignores both.
/// </summary>
public static class StateDetails
{
    public static JsonObject Details(AppConfig config, bool zoomShowing, bool drawShowing)
    {
        var mirror = new JsonObject();
        if (PointerConfig.Mirror(config).CameraID is { Length: > 0 } camera) mirror["camera"] = camera;
        var keystrokes = PointerConfig.Keystrokes(config);
        var desktop = PointerConfig.Desktop(config);
        return new JsonObject
        {
            ["mirror"] = mirror,
            ["keystrokes"] = new JsonObject { ["keys"] = keystrokes.ShowKeys, ["sound"] = keystrokes.SoundEnabled },
            ["focusDim"] = new JsonObject { ["mode"] = desktop.DimMode == DimMode.ActiveWindow ? "activeWindow" : "allWindowsOfActiveApp", ["strength"] = Math.Round(desktop.DimStrength, 2) },
            ["hideDesktop"] = new JsonObject(),
            ["zoom"] = new JsonObject { ["showing"] = zoomShowing },
            ["draw"] = new JsonObject { ["showing"] = drawShowing },
        };
    }

    public static JsonObject FirstRun(bool welcomeShown) => new() { ["welcomeShown"] = welcomeShown };
}
