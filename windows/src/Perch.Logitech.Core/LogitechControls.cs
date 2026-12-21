using Perch.Core.Config;

namespace Perch.Logitech.Core;

/// <summary>One control a Logitech model offers, as the Controls page lists it.</summary>
public sealed record ControlEntry(Trigger Trigger, string Name, string Label, bool Placed = true)
{
    /// <summary>The control id for a HID++ control; the button number (zero based) for a standard mouse button.</summary>
    public int Value => Trigger.Value;
    public bool IsHidpp => Trigger.Kind == Trigger.Control;
}

/// <summary>
/// What the Logitech control IDs (CIDs) mean. The ids come from the devices themselves (HID++ REPROG_CONTROLS_V4); the names
/// and the Spotlight's are from Logitech's own app data, as the Mac app has them.
/// </summary>
public static class LogitechControls
{
    public const int LeftClick = 0x50, RightClick = 0x51, MiddleClick = 0x52;
    public const int Back = 0x53, Forward = 0x56;
    public const int GestureButton = 0xC3, SmartShiftButton = 0xC4, DpiChange = 0xD7, HapticPanel = 0x1A0;
    /// <summary>Spotlight: the pointer button, and the long-press events of the next and back buttons.</summary>
    public const int PointerButton = 0xD8, HoldNext = 0xDA, HoldBack = 0xDC;
    /// <summary>Spotlight 2: Next and Back presses, the hard press of the force-sensing highlight button, and the side Action button.</summary>
    public const int Next = 0xD9, PresenterBack = 0xDB, HighlightHard = 0x1A8, ActionButton = 0xFB;
    /// <summary>Not real control IDs: the MX thumb wheel turning left and right, one step at a time.</summary>
    public const int ThumbLeft = 0xF001, ThumbRight = 0xF002;
    public const int HighlightLight = 0x50, ActionButtonLong = 0xFC;

    /// <summary>How far the thumb wheel must turn for one step (the Mac's value).</summary>
    public const int ThumbNotch = 14;

    private static ControlEntry C(int cid, string name, string label, bool placed = true) => new(new Trigger(Trigger.Control, cid), name, label, placed);

    /// <summary>The controls Perch lists for a model, from the Mac app's layouts. Only controls that can be taken over appear.</summary>
    public static IReadOnlyList<ControlEntry> For(string kind) => kind switch
    {
        DeviceKinds.MxMaster3S => new[]
        {
            C(MiddleClick, "Middle button (wheel click)", "1"),
            C(SmartShiftButton, "Top button (SmartShift)", "2"),
            C(Forward, "Forward", "3"),
            C(Back, "Back", "4"),
            C(GestureButton, "Gesture button (thumb)", "5"),
            C(ThumbLeft, "Thumb wheel: left", "6"),
            C(ThumbRight, "Thumb wheel: right", "7"),
        },
        DeviceKinds.MxMaster4 => new[]
        {
            C(MiddleClick, "Middle button (wheel click)", "1"),
            C(SmartShiftButton, "Top button (SmartShift)", "2"),
            C(Forward, "Forward", "3"),
            C(Back, "Back", "4"),
            C(GestureButton, "Gesture button (thumb)", "5"),
            C(HapticPanel, "Haptic Sense panel", "6"),
            C(ThumbLeft, "Thumb wheel: left", "7"),
            C(ThumbRight, "Thumb wheel: right", "8"),
        },
        Models.Spotlight1 => new[]
        {
            C(PointerButton, "Pointer button", "1"),
            C(HoldNext, "Next button (long press)", "2"),
            C(HoldBack, "Back button (long press)", "3"),
        },
        DeviceKinds.Spotlight2 => new[]
        {
            C(HighlightLight, "Highlight button (light press)", "1"),
            C(PointerButton, "Highlight button (firm press)", "2"),
            C(HighlightHard, "Highlight button (hardest press)", "3"),
            C(PresenterBack, "Back", "4"),
            C(HoldBack, "Back (long press)", "5"),
            C(ActionButton, "Action button", "6"),
            C(ActionButtonLong, "Action button (long press)", "7"),
            C(Next, "Next", "8"),
            C(HoldNext, "Next (long press)", "9"),
            C(0x1B0, "Extra control 0x1B0", "", false),
        },
        DeviceKinds.ProX2Superstrike => new[]
        {
            new ControlEntry(Trigger.Button(0), "Left button", "1"),
            new ControlEntry(Trigger.Button(1), "Right button", "2"),
            new ControlEntry(Trigger.Button(2), "Middle button (wheel click)", "3"),
            new ControlEntry(Trigger.Button(3), "Back (side)", "4"),
            new ControlEntry(Trigger.Button(4), "Forward (side)", "5"),
        },
        _ => Array.Empty<ControlEntry>(),
    };

    /// <summary>Names for control ids the model tables do not cover (from the Mac probe), used for a mouse Perch has no layout for.</summary>
    private static readonly IReadOnlyDictionary<int, string> generic = new Dictionary<int, string>
    {
        [0x50] = "Left click", [0x51] = "Right click", [0x52] = "Middle click", [0x53] = "Back", [0x56] = "Forward",
        [0xC3] = "Gesture button", [0xC4] = "SmartShift button", [0xD7] = "DPI change",
        [ThumbLeft] = "Thumb wheel: left", [ThumbRight] = "Thumb wheel: right",
    };

    /// <summary>A readable name for a control id on a model (the model's own name for it, then the general one, then the number).</summary>
    public static string NameOf(int cid, string? kind = null)
    {
        if (kind != null)
        {
            var own = For(kind).FirstOrDefault(c => c.IsHidpp && c.Value == cid);
            if (own != null) return own.Name;
        }
        return generic.TryGetValue(cid, out var n) ? n : $"Control 0x{cid:X}";
    }

    /// <summary>The standard job of controls that behave like an ordinary mouse button when nothing has taken them over (the Mac's defaults).</summary>
    public static string DefaultActionId(int cid) => cid switch
    {
        LeftClick => "leftClick",
        RightClick => "rightClick",
        MiddleClick => "middleClick",
        Back => "mouseBack",
        Forward => "mouseForward",
        ThumbLeft => "scrollLeft",
        ThumbRight => "scrollRight",
        _ => "none",
    };

    /// <summary>The controls of one device to look at when deciding what to take over: what it reports, plus the thumb wheel's two steps.</summary>
    public static bool IsThumbStep(int cid) => cid is ThumbLeft or ThumbRight;
}
