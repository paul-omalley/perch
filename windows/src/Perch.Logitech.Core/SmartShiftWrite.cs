namespace Perch.Logitech.Core;

public enum SmartShiftFeature { Basic, Enhanced }

/// <summary>Plans the SmartShift writes for both 0x2110 (basic) and 0x2111 (enhanced/tunable torque).</summary>
public static class SmartShiftWrite
{
    public const int Off = 255;

    public static List<byte[]> Plan(
        SmartShiftFeature feature,
        HidppSmartShiftState current,
        DeviceSettingsDto settings,
        HidppSmartShiftCapabilities? capabilities)
    {
        var result = new List<byte[]>();
        if (feature == SmartShiftFeature.Basic && settings.WheelMode == null && settings.SmartShift == null && settings.SmartShiftThreshold == null)
            return result;

        var defaultThreshold = capabilities?.DefaultAutoDisengage ?? 10;
        var mode = settings.WheelModeValue ?? current.Mode;

        bool smartShiftOn;
        if (settings.SmartShift is { } chosen) smartShiftOn = chosen;
        else if (settings.SmartShiftThreshold != null) smartShiftOn = true;
        else smartShiftOn = feature == SmartShiftFeature.Basic || current.AutoDisengage != Off;

        int threshold;
        if (mode == WheelStyle.FreeSpin)
            threshold = Math.Clamp(settings.SmartShiftThreshold ?? current.AutoDisengage, 1, 255);
        else if (!smartShiftOn)
            threshold = Off;
        else
        {
            var kept = current.AutoDisengage == Off ? defaultThreshold : current.AutoDisengage;
            threshold = Math.Clamp(settings.SmartShiftThreshold ?? kept, 1, 50);
        }

        var modeByte = (byte)(mode == WheelStyle.FreeSpin ? 1 : 2);
        if (feature == SmartShiftFeature.Basic)
        {
            if (mode == current.Mode && threshold == current.AutoDisengage) return result;
            result.Add(new[] { modeByte, (byte)threshold, (byte)0 });
            return result;
        }

        var chosenTorque = capabilities?.TunableTorque == true ? settings.ScrollForce : null;
        var torque = Math.Clamp(chosenTorque ?? current.Torque ?? capabilities?.DefaultTorque ?? 75, 1, 100);
        if (mode == current.Mode && threshold == current.AutoDisengage && torque == current.Torque) return result;

        var real = new[] { modeByte, (byte)threshold, (byte)torque };
        var onlyTorqueChanges = mode == current.Mode && threshold == current.AutoDisengage;
        if (onlyTorqueChanges && threshold == Off)
        {
            result.Add(new[] { modeByte, (byte)Math.Clamp(defaultThreshold, 1, 50), (byte)torque });
        }
        result.Add(real);
        return result;
    }
}
