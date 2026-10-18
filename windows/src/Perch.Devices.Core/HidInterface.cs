namespace Perch.Devices.Core;

/// <summary>
/// One HID interface as the Devices feature sees it: just enough to classify a device and pick the channel to talk to.
/// The Windows part fills it in from the HID layer; the logic here never touches Windows.
/// </summary>
public sealed record HidInterface(
    ushort Vid,
    ushort Pid,
    ushort UsagePage,
    ushort Usage,
    int InputLength = 0,
    int FeatureLength = 0,
    string? Product = null,
    string? Manufacturer = null,
    string Path = "",
    // MaxButtons: the highest button number the interface declares (page 9), when known; null when it could not be read.
    int? MaxButtons = null,
    // FeatureReportIds: the report ids of its feature reports, when known; null when they could not be read.
    IReadOnlyList<int>? FeatureReportIds = null,
    // HasXY: whether its input reports carry pointer movement (generic desktop X and Y); null when it could not be read.
    bool? HasXY = null)
{
    public bool IsMouseCollection => UsagePage == 1 && Usage == 2;
    public bool IsKeyboardCollection => UsagePage == 1 && Usage == 6;
    /// <summary>A vendor-defined channel (usage pages FF00 and up).</summary>
    public bool IsVendorChannel => UsagePage >= 0xFF00;
    public string UsbId => $"{Vid:x4}:{Pid:x4}";
}
