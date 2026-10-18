using Perch.Core.Input;

namespace Perch.Core.Config;

public sealed record ControlInfo(Trigger Trigger, string Title);

/// <summary>The controls the settings window offers for a device, and readable names for any trigger in a file.</summary>
public static class ControlCatalog
{
    private static readonly List<Func<string?, IEnumerable<ControlInfo>>> providers = new();
    private static readonly object gate = new();

    /// <summary>
    /// Let a feature list the controls of its own devices (a Logitech mouse's buttons, say). If any provider has controls for a
    /// device, they replace the standard middle, back and forward buttons (the feature takes those over itself); the wheel and tilt stay.
    /// </summary>
    public static void RegisterProvider(Func<string?, IEnumerable<ControlInfo>> provider)
    {
        lock (gate) providers.Add(provider);
    }

    public static IReadOnlyList<ControlInfo> For(string? device)
    {
        List<ControlInfo> own = new();
        lock (gate)
            foreach (var p in providers)
                try { foreach (var c in p(device)) if (own.All(x => x.Trigger != c.Trigger)) own.Add(c); } catch { /* a provider must never break the page */ }
        var standard = Standard(device);
        if (own.Count == 0) return standard;
        if (device == "trackpad") return own;      // a touchpad has gestures only: no wheel to turn or tilt
        var wheel = standard.Where(c => c.Trigger.Kind == Trigger.Wheel);
        return own.Concat(wheel).ToList();
    }

    private static IReadOnlyList<ControlInfo> Standard(string? device)
    {
        var list = new List<ControlInfo>
        {
            new(Trigger.Button(2), "Middle button (wheel press)"),
            new(Trigger.Button(3), "Back (button 4)"),
            new(Trigger.Button(4), "Forward (button 5)"),
        };
        if (device is DeviceKinds.IstPro or DeviceKinds.Huge or null)
        {
            list.Add(new(Trigger.Button(5), device == DeviceKinds.Huge ? "Fn1 (button 6)" : "Button 6"));
            list.Add(new(Trigger.Button(6), device == DeviceKinds.Huge ? "Fn2 (button 7)" : "Button 7"));
            list.Add(new(Trigger.Button(7), device == DeviceKinds.Huge ? "Fn3 (button 8)" : "Button 8"));
        }
        list.Add(new(Trigger.WheelNotch(WheelDirection.Up), "Wheel up"));
        list.Add(new(Trigger.WheelNotch(WheelDirection.Down), "Wheel down"));
        list.Add(new(Trigger.WheelNotch(WheelDirection.TiltLeft), "Tilt left"));
        list.Add(new(Trigger.WheelNotch(WheelDirection.TiltRight), "Tilt right"));
        return list;
    }

    /// <summary>A readable name for any trigger, including ones this app does not offer (so nothing in a file is hidden).</summary>
    public static string Title(Trigger t, string? device = null)
    {
        var known = For(device).FirstOrDefault(c => c.Trigger == t);
        if (known != null) return known.Title;
        return t.Kind switch
        {
            Trigger.HidBit => t.Value switch { 0 => "Left button", 1 => "Right button", _ => $"Button {t.Value + 1}" },
            Trigger.Wheel => Enum.IsDefined(typeof(WheelDirection), t.Value) ? ((WheelDirection)t.Value).ToString() : $"Wheel {t.Value}",
            Trigger.Key => KeyTriggers.WindowsVkFor(t.Value) is { } vk ? $"Key F{vk - 0x7C + 13}" : $"Key (macOS code {t.Value})",
            Trigger.Control => $"Logitech control 0x{t.Value:X}",
            _ => $"{t.Kind} {t.Value}",
        };
    }
}
