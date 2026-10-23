namespace Perch.Keyboards.Core;

/// <summary>
/// The arithmetic of a keyboard's own settings page (from the definition's <c>settings</c>): how wide each QMK setting is, how a control's value maps to the stored bytes, and
/// the read-modify-write a switch needs when several switches share one setting through <c>bit</c>. Reads use <c>FE 0A</c>; writes use <c>FE 0B</c>
/// (qsid u16 little-endian, then the value little-endian) and are always read back.
/// </summary>
public static class VialSettings
{
    /// <summary>Bytes of the stored value: an integer's declared width; a choice needs 2 bytes only above 256 variants; a switch needs enough bytes to hold its bit.</summary>
    public static int Width(VialSettingField f) => f.Type switch
    {
        VialSettingType.Integer => f.Width is 2 or 4 ? f.Width!.Value : f.Max is > 0xFFFF ? 4 : f.Max is > 0xFF ? 2 : 1,
        VialSettingType.Select => f.Variants.Count > 256 ? 2 : 1,
        VialSettingType.Boolean => f.Width is 1 or 2 or 4 ? f.Width!.Value : (f.Bit ?? 0) >= 16 ? 4 : (f.Bit ?? 0) >= 8 ? 2 : 1,
        _ => 1,
    };

    /// <summary>The control's value from the stored value: 0 or 1 for a switch, the index for a choice, the number for an integer.</summary>
    public static long ValueOf(VialSettingField f, long stored) =>
        f.Type == VialSettingType.Boolean ? (stored >> (f.Bit ?? 0)) & 1 : stored;

    /// <summary>The value to store for a control's new value. For a switch the other bits of <paramref name="currentStored"/> are kept. Integers are held inside their min and max.</summary>
    public static long StoredFor(VialSettingField f, long currentStored, long value)
    {
        switch (f.Type)
        {
            case VialSettingType.Boolean:
                var bit = 1L << (f.Bit ?? 0);
                return value != 0 ? currentStored | bit : currentStored & ~bit;
            case VialSettingType.Select:
                return Math.Clamp(value, 0, Math.Max(0, f.Variants.Count - 1));
            default:
                return Math.Clamp(value, f.Min ?? 0, f.Max ?? ((1L << (8 * Width(f))) - 1));
        }
    }

    /// <summary>The bytes' worth of a value, masked to the field's width.</summary>
    public static long Mask(VialSettingField f, long stored) => Width(f) >= 4 ? stored & 0xFFFFFFFFL : stored & ((1L << (8 * Width(f))) - 1);

    /// <summary>Every field the page can draw (an unknown type is left out).</summary>
    public static IEnumerable<VialSettingField> Drawable(VialSettingGroup g) => g.Fields.Where(f => f.Type != VialSettingType.Unknown);
}
