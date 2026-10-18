using Perch.Core.Config;

namespace Perch.Devices.Core;

public enum PlannedKind { IstPro, Huge, OtherMouse }

/// <summary>A device the Devices feature lists on the Home page. <c>What</c> says which sort: the IST Pro, the HUGE, or any other mouse.</summary>
public sealed record PlannedDevice(
    string Kind,
    string Title,
    string? Subtitle,
    bool Connected,
    PlannedKind What,
    int Vid,
    int Pid,
    string? Maker,
    string Source,
    ElecomCatalog.Entry? Catalogued);

public static class DevicePlanner
{
    /// <summary>The HUGE's product ids: wired and wireless (two generations).</summary>
    public static readonly IReadOnlyList<ushort> HugePids = new ushort[] { 0x010C, 0x010D, 0x011C, 0x019B };

    /// <summary>Vendors whose mouse collection belongs to a keyboard (the Keyboards feature owns them): VIA boards and Keychron.</summary>
    public static readonly IReadOnlyList<ushort> KeyboardVendors = new ushort[] { 0x4F57, 0x3434 };

    public const ushort LogitechVendor = 0x046D;

    public static bool IsHuge(ushort vid, ushort pid) => vid == ElecomIstPro.VendorId && HugePids.Contains(pid);
    public static bool IsIstPro(ushort vid, ushort pid) => vid == ElecomIstPro.VendorId && ElecomIstPro.IsIstProPid(pid);

    /// <summary>The device kind the config uses for a mouse found by its USB id: <c>usb-vvvv-pppp</c>, as on the Mac.</summary>
    public static string UsbKind(ushort vid, ushort pid) => $"usb-{vid:x4}-{pid:x4}";

    /// <summary>
    /// Is this a mouse for the generic list: a HID mouse that no other feature owns? Logitech devices are named over HID++ by the Logitech
    /// feature, keyboards with a mouse collection belong to the Keyboards feature, and the IST Pro and HUGE are listed separately.
    /// A mouse whose descriptor declares fewer than two buttons is not a mouse for Perch to manage (when the count is unknown it is let through).
    /// </summary>
    public static bool IsGenericMouse(HidInterface h)
    {
        if (!h.IsMouseCollection || h.Vid == 0) return false;
        if (h.Vid == LogitechVendor || KeyboardVendors.Contains(h.Vid)) return false;
        if (IsIstPro(h.Vid, h.Pid) || IsHuge(h.Vid, h.Pid)) return false;
        if (h.HasXY == false) return false;                      // buttons but no pointer movement: not a pointing device
        return h.MaxButtons == null || h.MaxButtons >= 2;
    }

    /// <summary>
    /// Is the whole device (every interface Windows lists for this vendor and product) a real mouse? Not if it is also a touchpad, pen,
    /// touch screen or dial (usage page 0D), a game controller, or a keyboard (a keyboard that shows a mouse part for mouse keys). A mouse
    /// that sends keystrokes from a keyboard-style interface (the Glorious Model D) is kept when its product name says it is a mouse.
    /// </summary>
    public static bool IsRealMouse(IReadOnlyList<HidInterface> device)
    {
        if (device.Any(h => h.UsagePage == 0x0D)) return false;
        if (device.Any(h => h.UsagePage == 1 && h.Usage is 4 or 5)) return false;
        if (device.Any(h => h.IsKeyboardCollection))
            return device.Any(h => (h.Product ?? "").Contains("mouse", StringComparison.OrdinalIgnoreCase));
        return true;
    }

    /// <summary>The ELECOM driver's own virtual pointer ports (elecommousedevice#elcmoufilter...) and anything else that calls itself virtual.</summary>
    public static bool IsVirtualName(string? text) => text != null && text.Contains("virtual", StringComparison.OrdinalIgnoreCase);

    public static bool IsVirtualPath(string? path) =>
        path != null && (path.Contains("elecommousedevice", StringComparison.OrdinalIgnoreCase) || path.Contains("elcmou", StringComparison.OrdinalIgnoreCase));

    /// <summary>
    /// Is this device a virtual pointer rather than a real mouse? True when any interface's product or maker says "virtual", or its path is one
    /// of ELECOM's filter or virtual device paths. A mouse ELECOM's catalogue names (and the IST Pro and HUGE) is never virtual, whatever its strings say.
    /// </summary>
    public static bool IsVirtualDevice(IReadOnlyList<HidInterface> device, ElecomCatalog catalog)
    {
        if (device.Count == 0) return false;
        var first = device[0];
        if (IsIstPro(first.Vid, first.Pid) || IsHuge(first.Vid, first.Pid)) return false;
        if (first.Vid == ElecomIstPro.VendorId && catalog.ForPid(first.Pid) != null) return false;
        return device.Any(h => IsVirtualName(h.Product) || IsVirtualName(h.Manufacturer) || IsVirtualPath(h.Path));
    }

    /// <summary>
    /// What to list for the HID interfaces present now. Every other mouse is remembered in <paramref name="registry"/> (so it shows as
    /// "not connected" once unplugged); the registry is changed in place and <paramref name="registryChanged"/> says whether to save it.
    /// </summary>
    public static IReadOnlyList<PlannedDevice> Plan(IReadOnlyList<HidInterface> hid, MouseRegistry registry, ElecomCatalog catalog, out bool registryChanged)
    {
        registryChanged = false;
        var result = new List<PlannedDevice>();

        // The IST Pro: the dongle (a wireless mouse) and/or the cable.
        var ist = hid.Where(h => IsIstPro(h.Vid, h.Pid)).Select(h => h.Pid).Distinct().ToList();
        if (ist.Count > 0)
        {
            var parts = new List<string>();
            if (ist.Contains(ElecomIstPro.DonglePid)) parts.Add("Bridge G1000 dongle");
            if (ist.Contains(ElecomIstPro.WiredPid)) parts.Add("cable");
            result.Add(new PlannedDevice(DeviceKinds.IstPro, "IST Pro", Capital(string.Join(" and ", parts)), true, PlannedKind.IstPro,
                                         ElecomIstPro.VendorId, ist[0], "ELECOM", "built in", null));
        }

        // The HUGE: wired or wireless, by product id.
        var huge = hid.Where(h => IsHuge(h.Vid, h.Pid)).Select(h => h.Pid).Distinct().OrderBy(p => p).ToList();
        if (huge.Count > 0)
        {
            var labels = huge.Select(p => catalog.ForPid(p)?.ConnectLabel ?? "Connected").Distinct().ToList();
            result.Add(new PlannedDevice(DeviceKinds.Huge, "HUGE", string.Join(" and ", labels), true, PlannedKind.Huge,
                                         ElecomIstPro.VendorId, huge[0], "ELECOM", "built in", catalog.ForPid(huge[0])));
        }

        // Every other mouse, one entry per vendor and product (one mouse shows several interfaces).
        var seen = new HashSet<string>();
        foreach (var group in hid.Where(IsGenericMouse).GroupBy(h => (h.Vid, h.Pid)).OrderBy(g => g.Key.Vid).ThenBy(g => g.Key.Pid))
        {
            var kind = UsbKind(group.Key.Vid, group.Key.Pid);
            if (registry.IsIgnored(kind)) continue;
            seen.Add(kind);                                   // (also when skipped below, so it is not shown as "seen before" while plugged in)
            var device = hid.Where(h => h.Vid == group.Key.Vid && h.Pid == group.Key.Pid).ToList();
            if (IsVirtualDevice(device, catalog))
            {
                if (registry.Forget(kind)) registryChanged = true;      // an earlier version may have remembered it
                continue;
            }
            if (!IsRealMouse(device)) continue;
            var best = group.OrderByDescending(h => h.MaxButtons ?? 0).First();
            // A saved name or choice wins over what the mouse reports, so a rename or a picked model sticks.
            var traits = registry.Get(kind);
            if (traits == null)
            {
                traits = Describe(best, catalog);
                registry.Register(kind, traits);
                registryChanged = true;
            }
            var entry = traits.Family == "elecom" ? catalog.ForPid(traits.ProductID) : null;
            result.Add(new PlannedDevice(kind, traits.Name, Subtitle(traits, entry), true, PlannedKind.OtherMouse, group.Key.Vid, group.Key.Pid,
                                         traits.Maker, traits.Source, entry));
        }

        // Mice seen before that are not here now.
        var stale = new List<string>();
        foreach (var kind in registry.Order)
        {
            if (seen.Contains(kind) || registry.IsIgnored(kind)) continue;
            var t = registry.Get(kind);
            if (t == null) continue;
            if (IsVirtualName(t.Name) && !(t.VendorID == ElecomIstPro.VendorId && catalog.ForPid(t.ProductID) != null)) { stale.Add(kind); continue; }
            var entry = t.Family == "elecom" ? catalog.ForPid(t.ProductID) : null;
            result.Add(new PlannedDevice(kind, t.Name, "Seen before", false, PlannedKind.OtherMouse, t.VendorID, t.ProductID, t.Maker, t.Source, entry));
        }
        foreach (var k in stale) { registry.Forget(k); registryChanged = true; }
        return result;
    }

    /// <summary>What a mouse's descriptor and the ELECOM catalogue say about it.</summary>
    public static MouseTraits Describe(HidInterface h, ElecomCatalog catalog)
    {
        var product = (h.Product ?? "").Trim();
        var maker = (h.Manufacturer ?? "").Trim();
        if (h.Vid == ElecomIstPro.VendorId && catalog.ForPid(h.Pid) is { } known)
        {
            return new MouseTraits
            {
                Name = $"ELECOM {known.Name}", Maker = "ELECOM", VendorID = h.Vid, ProductID = h.Pid, Family = "elecom",
                ButtonCount = known.Buttons, HasScrollWheel = known.Wheel, Photo = known.ImageFile, Source = "ELECOM Mouse Assistant's catalogue",
            };
        }
        return new MouseTraits
        {
            Name = product.Length > 0 ? product : $"Mouse {h.Vid:X4}:{h.Pid:X4}", Maker = maker, VendorID = h.Vid, ProductID = h.Pid,
            Family = h.Vid == ElecomIstPro.VendorId ? "elecom" : "other", ButtonCount = Math.Clamp(h.MaxButtons ?? 3, 2, 16), Source = "USB",
        };
    }

    /// <summary>The line under a generic mouse's name.</summary>
    public static string Subtitle(MouseTraits t, ElecomCatalog.Entry? entry)
    {
        if (entry != null) return entry.ConnectLabel;
        return t.Maker.Length > 0 ? $"{t.Maker}, USB {t.VendorID:X4}:{t.ProductID:X4}" : $"USB {t.VendorID:X4}:{t.ProductID:X4}";
    }

    /// <summary>Apply a model chosen from the ELECOM catalogue to an ELECOM mouse Perch did not recognise.</summary>
    public static void ApplyModel(MouseTraits traits, ElecomCatalog.Entry model)
    {
        traits.Name = $"ELECOM {model.Name}";
        traits.Maker = "ELECOM";
        traits.Family = "elecom";
        traits.ButtonCount = model.Buttons;
        traits.HasScrollWheel = model.Wheel;
        traits.Source = "chosen from ELECOM's model list";
        traits.Photo = model.ImageFile;
    }

    private static string Capital(string s) => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];
}
