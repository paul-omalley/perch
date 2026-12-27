using Perch.Core.Actions;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>Pure logic for the Pointer feature (no Windows calls), so it is tested on any machine.</summary>
public static class PointerKinds
{
    /// <summary>The id of the Pointer feature, used in the plans it supplies.</summary>
    public const string FeatureId = "pointer";

    /// <summary>The action kinds this feature runs.</summary>
    public static readonly string[] All = { ActionKinds.Effects, ActionKinds.PointerSpeed, ActionKinds.ScrollMode, ActionKinds.Gesture, ActionKinds.Ring };

    /// <summary>The kind the cursor ring's system actions are carried out under (see <see cref="RingActions"/>).</summary>
    public const string RingKind = "cursorRing";

    /// <summary>The named system actions the cursor ring owns: hold to open its lens, press to open and close it, and turn the ring on and off.</summary>
    public static readonly string[] RingActions = { "ringLens", "ringLensToggle", "cheatSheet", "cheatSheetToggle", "toggleCursorRing", "toggleKeystrokes", "toggleKeepAwake", "toggleHideDesktop", "toggleFocusDim", "toggleMirror", "toggleAlwaysOnTop", "zoomStill", "zoomDraw", "liveDraw", "liveDrawThrough", "coverBoxes", "coverEdit", "privacyCurtain", "breakTimer" };

    private static readonly object gate = new();
    private static bool registered;

    /// <summary>
    /// Teach the action planner that this feature owns effects, pointerSpeed, scrollMode and gesture, so a binding made on the Mac
    /// is runnable here (its control is swallowed and the feature is told when it goes down and up). Safe to call more than once.
    /// </summary>
    public static void Register()
    {
        lock (gate)
        {
            if (registered) return;
            registered = true;
            foreach (var kind in All)
            {
                var k = kind;
                ActionPlanner.RegisterKind(k, spec => new FeaturePlan(FeatureId, k, spec));
            }
            foreach (var name in RingActions)
                ActionPlanner.RegisterSystemAction(name, spec => new FeaturePlan(FeatureId, RingKind, spec));
            // A keyboard shortcut recorded on a Mac runs here through the same key table the hot keys use.
            MacShortcuts.KeyTable = code => MacKeyMap.WindowsVk(code);
        }
    }
}
