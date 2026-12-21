using Perch.Core.Config;
using Perch.Logitech.Core;

namespace Perch.Windows.Shell;

/// <summary>
/// One physical control and where its pin goes on the device photo. Positions are fractions (0 to 1) of the whole picture,
/// the same places the Mac app uses (Mouse Assistant's own for the ELECOM mice, Logitech Options+ for the Logitech ones).
/// </summary>
internal sealed record PinSpec(Trigger Trigger, string Name, string? Label, string? Symbol, double X, double Y, double? PinX = null, double? PinY = null)
{
    public bool IsCalledOut => PinX.HasValue && PinY.HasValue;
    public double DrawX => PinX ?? X;
    public double DrawY => PinY ?? Y;
    public bool IsWheel => Trigger.Kind == Trigger.Wheel;
}

internal sealed record DeviceLayout(string Name, string Kind, double CropX, double CropY, double CropW, double CropH, IReadOnlyList<PinSpec> Pins,
    double ButtonPin = 28, double WheelPin = 22)
{
    // ---------------------------------------------------------------- builders (offsets are percentages from the picture's centre, as on the Mac)

    private static PinSpec Button(int bit, string name, double ox, double oy, double? cx = null, double? cy = null) =>
        new(Trigger.Button(bit), name, (bit + 1).ToString(), null, 0.5 + ox / 100, 0.5 + oy / 100,
            cx.HasValue ? 0.5 + cx / 100 : null, cy.HasValue ? 0.5 + cy / 100 : null);

    private static PinSpec Wheel(WheelDirection d, string name, string symbol, double ox, double oy, double? cx = null, double? cy = null) =>
        new(Trigger.WheelNotch(d), name, null, symbol, 0.5 + ox / 100, 0.5 + oy / 100,
            cx.HasValue ? 0.5 + cx / 100 : null, cy.HasValue ? 0.5 + cy / 100 : null);

    private static PinSpec Logi(int cid, string name, string label, double x, double y, double? px = null, double? py = null) =>
        new(new Trigger(Trigger.Control, cid), name, label, null, x / 100, y / 100, px / 100, py / 100);

    // ---------------------------------------------------------------- the built-in devices

    private static readonly DeviceLayout IstPro = new("ELECOM IST Pro", DeviceKinds.IstPro, 0.26, 0.12, 0.48, 0.78, new[]
    {
        Button(0, "Main button", -4.0, -27.5),
        Button(1, "Sub button", 7.2, -30.4),
        Button(2, "Middle button (wheel click)", 4.0, -22.0),
        Button(3, "Back", -7.1, -17.6),
        Button(4, "Forward", -9.1, -25.5),
        Button(5, "Button 6", -5.2, 4.7),
        Button(6, "Button 7", -6.3, -2.7),
        Button(7, "Button 8", 14.5, -19.5),
        Wheel(WheelDirection.Up, "Wheel up", "up", 2.2, -28.0),
        Wheel(WheelDirection.Down, "Wheel down", "down", 4.5, -15.3),
        Wheel(WheelDirection.TiltLeft, "Wheel tilt left", "left", 0.0, -21.1),
        Wheel(WheelDirection.TiltRight, "Wheel tilt right", "right", 7.5, -22.7),
    });

    // The HUGE's side view packs eight controls into a few pixels, so their pins are called out into a column between the two views.
    private static readonly DeviceLayout Huge = new("ELECOM HUGE", DeviceKinds.Huge, 0.08, 0.12, 0.78, 0.70, new[]
    {
        Button(0, "Main button", 22.8, 2.9, 6, 16),
        Button(1, "Sub button", -15.7, -23.6),
        Button(2, "Middle button (wheel click)", 24.9, -4.7, 6, -8),
        Button(3, "Back", 28.8, -2.4, 6, 4),
        Button(4, "Forward", 27.1, -12.0, 6, -26),
        Button(5, "Fn1 (button 6)", -36.3, -17.1),
        Button(6, "Fn2 (button 7)", -33.1, -12.2),
        Button(7, "Fn3 (button 8)", -11.5, -20.7),
        Wheel(WheelDirection.Up, "Wheel up", "up", 24.0, -9.3, 6, -20),
        Wheel(WheelDirection.Down, "Wheel down", "down", 26.0, -0.4, 6, 10),
        Wheel(WheelDirection.TiltLeft, "Wheel tilt left", "left", 22.3, -3.5, 6, -2),
        Wheel(WheelDirection.TiltRight, "Wheel tilt right", "right", 27.4, -6.2, 6, -14),
    }, ButtonPin: 22, WheelPin: 20);

    private static readonly DeviceLayout MxMaster3S = new("Logitech MX Master 3S", DeviceKinds.MxMaster3S, 0, 0, 1, 1, new[]
    {
        Logi(LogitechControls.MiddleClick, "Middle button (wheel click)", "1", 71, 15),
        Logi(LogitechControls.SmartShiftButton, "Top button (SmartShift)", "2", 81, 34),
        Logi(LogitechControls.Forward, "Forward", "3", 35, 43),
        Logi(LogitechControls.Back, "Back", "4", 41, 53.5),
        Logi(LogitechControls.GestureButton, "Gesture button (thumb)", "5", 8, 58),
        Logi(LogitechControls.ThumbLeft, "Thumb wheel: left", "6", 55, 50, 24, 47),
        Logi(LogitechControls.ThumbRight, "Thumb wheel: right", "7", 55, 53, 24, 54),
    });

    private static readonly DeviceLayout MxMaster4 = new("Logitech MX Master 4", DeviceKinds.MxMaster4, 0, 0, 1, 1, new[]
    {
        Logi(LogitechControls.MiddleClick, "Middle button (wheel click)", "1", 73, 22),
        Logi(LogitechControls.SmartShiftButton, "Top button (SmartShift)", "2", 80.5, 42.5),
        Logi(LogitechControls.Forward, "Forward", "3", 45, 48.5),
        Logi(LogitechControls.Back, "Back", "4", 47.3, 60),
        Logi(LogitechControls.GestureButton, "Gesture button (thumb)", "5", 39.8, 39),
        Logi(LogitechControls.HapticPanel, "Haptic Sense panel", "6", 30.4, 48.9),
        Logi(LogitechControls.ThumbLeft, "Thumb wheel: left", "7", 56.5, 56.4, 60, 76),
        Logi(LogitechControls.ThumbRight, "Thumb wheel: right", "8", 56.5, 56.4, 72, 70),
    });

    private static readonly DeviceLayout Spotlight1 = new("Logitech Spotlight", "spotlight1", 0, 0, 1, 0.62, new[]
    {
        Logi(LogitechControls.PointerButton, "Pointer button", "1", 50, 13.5),
        Logi(LogitechControls.HoldNext, "Next button (long press)", "2", 50, 28.2),
        Logi(LogitechControls.HoldBack, "Back button (long press)", "3", 50, 43.1),
    });

    private static readonly DeviceLayout Spotlight2 = new("Logitech Spotlight 2", DeviceKinds.Spotlight2, 0, 0, 1, 0.68, new[]
    {
        Logi(LogitechControls.HighlightLight, "Highlight button (light press)", "1", 47, 15, 12, 7),
        Logi(LogitechControls.PointerButton, "Highlight button (firm press)", "2", 50, 19, 12, 14),
        Logi(LogitechControls.HighlightHard, "Highlight button (hardest press)", "3", 53, 23, 12, 21),
        Logi(LogitechControls.PresenterBack, "Back", "4", 40, 32, 12, 30),
        Logi(LogitechControls.HoldBack, "Back (long press)", "5", 44, 35, 12, 37),
        Logi(LogitechControls.ActionButton, "Action button", "6", 64.8, 15.8, 88, 10),
        Logi(LogitechControls.ActionButtonLong, "Action button (long press)", "7", 64.8, 18.2, 88, 17),
        Logi(LogitechControls.Next, "Next", "8", 56, 32, 88, 30),
        Logi(LogitechControls.HoldNext, "Next (long press)", "9", 59, 35, 88, 37),
    });

    // The side buttons sit on the left flank, out of sight from above, so their pins are called out to the side.
    private static readonly DeviceLayout ProX2Superstrike = new("Logitech G PRO X2 SUPERSTRIKE", DeviceKinds.ProX2Superstrike, 0, 0, 1, 1, new[]
    {
        Button(0, "Left button", -20, -30),
        Button(1, "Right button", 20, -30),
        Button(2, "Middle button (wheel click)", 0, -35),
        Button(3, "Back (side)", -45, -4, -60, 2),
        Button(4, "Forward (side)", -45, -14, -60, -14),
    });

    /// The layout to draw for a device kind, or null when Perch has no picture-and-pins for it (the list stands alone then).
    public static DeviceLayout? For(string? kind) => kind switch
    {
        DeviceKinds.IstPro => IstPro,
        DeviceKinds.Huge => Huge,
        DeviceKinds.MxMaster3S => MxMaster3S,
        DeviceKinds.MxMaster4 => MxMaster4,
        "spotlight1" => Spotlight1,
        DeviceKinds.Spotlight2 => Spotlight2,
        DeviceKinds.ProX2Superstrike => ProX2Superstrike,
        _ => null,
    };
}
