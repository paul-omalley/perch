namespace Perch.Keyboards.Core;

/// <summary>Controls that run something in the firmware rather than hold a setting, in the order the page offers them (gentlest first).</summary>
public enum FirmwareAction { Reboot, Bootloader, ClearSettings }

/// <summary>What a definition's menus mean for the Lighting page: which controls hold settings, which run firmware actions, and what is showing.</summary>
public static class ViaMenuModel
{
    /// <summary>
    /// Which firmware action a control runs, if it runs one. Recognised by what it is called and by where it lives (channel 16, value ids 1 to 3 are erase,
    /// update mode and restart on these keyboards), so a definition that calls one of them something else, or shows it as a plain toggle, cannot get it past.
    /// </summary>
    public static FirmwareAction? ActionOf(ViaMenu control)
    {
        var byName = control.Address?.Name switch
        {
            "id_cp_kbd_reboot" => FirmwareAction.Reboot,
            "id_cp_kbd_dfu" => FirmwareAction.Bootloader,
            "id_cp_eeprom_reset" => FirmwareAction.ClearSettings,
            _ => (FirmwareAction?)null,
        };
        if (byName != null) return byName;
        if (control.Address is { Channel: 16 } a && a.Ids.Length > 0)
            return a.Ids[0] switch { 1 => FirmwareAction.Bootloader, 2 => FirmwareAction.ClearSettings, 3 => FirmwareAction.Reboot, _ => null };
        return null;
    }

    /// <summary>The controls whose value can be read and set (not the firmware actions, not ones this version cannot show).</summary>
    public static List<ViaMenu> SettingControls(ViaDefinition definition) =>
        definition.Menus.SelectMany(m => m.Controls).Where(c => c.Kind != ViaMenuKind.Unsupported && ActionOf(c) == null).ToList();

    /// <summary>A menu's groups; entries that sit directly in a menu are gathered into one unnamed group.</summary>
    public static List<ViaMenu> Sections(ViaMenu menu)
    {
        var groups = menu.Children.Where(c => c.Kind == ViaMenuKind.Group).ToList();
        return groups;
    }

    /// <summary>The controls of a group to show, firmware actions last and gentlest first, with those whose condition fails left out.</summary>
    public static List<ViaMenu> ControlsToShow(ViaMenu group, IReadOnlyDictionary<string, int> values)
    {
        var order = Enum.GetValues<FirmwareAction>().ToList();
        return group.Children
            .Where(c => c.Address != null && c.Kind != ViaMenuKind.Unsupported && c.Kind != ViaMenuKind.Group)
            .Select((c, i) => (c, i))
            .OrderBy(t => ActionOf(t.c) is { } a ? order.IndexOf(a) : -1)
            .ThenBy(t => t.i)
            .Select(t => t.c)
            .Where(c => ViaMenuCondition.IsShown(c.ShowIf, values))
            .ToList();
    }

    /// <summary>The names of controls that other controls' conditions look at: changing one of these may show or hide others.</summary>
    public static HashSet<string> Dependencies(ViaDefinition definition) =>
        definition.Menus.SelectMany(m => m.Controls).SelectMany(c => ViaMenuCondition.Names(c.ShowIf)).ToHashSet();

    /// <summary>The sentence to show before a firmware action runs.</summary>
    public static (string Title, string Message, string Button) Confirmation(FirmwareAction action) => action switch
    {
        FirmwareAction.Reboot => ("Restart the keyboard?", "It disconnects for a few seconds and comes back by itself.", "Restart"),
        FirmwareAction.Bootloader => ("Put the keyboard into update mode?", "It stops working as a keyboard until you unplug it and plug it in again, or flash new firmware.", "Enter update mode"),
        _ => ("Erase the keyboard's saved settings?",
              "This resets the keys, macros and settings stored in the keyboard to the firmware's defaults. Perch saves a copy of your keys first, but never saves macros (they can hold passwords): "
              + "if you want them, save a layout with \"Include macros\" ticked before you go on.", "Erase settings"),
    };

    /// <summary>Colour presets for the colour controls: hue and saturation words the keyboard understands.</summary>
    public static readonly (string Name, int Value)[] ColourPresets =
    {
        ("Red", 0x00FF), ("Orange", 0x14FF), ("Yellow", 0x2BFF), ("Green", 0x55FF), ("Cyan", 0x80FF), ("Blue", 0xAAFF), ("Purple", 0xC0FF), ("Pink", 0xE0FF), ("White", 0x0000),
    };
}
