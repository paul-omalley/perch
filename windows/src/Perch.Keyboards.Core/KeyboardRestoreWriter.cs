namespace Perch.Keyboards.Core;

/// <summary>
/// The part of putting a keyboard back that writes lighting and settings values and a Keychron's own settings: one at a time, each read back, only the ones the plan lists, only on
/// a keyboard the caller has already checked is unlocked and has been read. Runs on the keyboard's own worker thread. Kept here (not in the window code) so it can be tried
/// against a simulated keyboard.
/// </summary>
public static class KeyboardRestoreWriter
{
    /// <summary>Returns how many values were written and how many the keyboard did not accept.</summary>
    public static (int Written, int Problems) WriteValues(ViaSession s, ViaDefinition definition, KeyboardRestorePlan plan)
    {
        var written = 0; var problems = 0;
        var controls = ViaMenuModel.SettingControls(definition).Where(c => c.Address != null).GroupBy(c => c.Address!.Name).ToDictionary(g => g.Key, g => g.First(), StringComparer.Ordinal);
        var channels = new SortedSet<byte>();
        foreach (var (name, value) in plan.MenuChanges)
        {
            if (!controls.TryGetValue(name, out var control)) continue;
            if (SettleAndWrite(s, control, value)) { channels.Add(control.Address!.Channel); written++; }
            else problems++;
        }
        foreach (var channel in channels) s.SaveChannel(channel);

        foreach (var change in plan.KeychronChanges)
        {
            bool ok;
            switch (change)
            {
                case KeychronChange.Debounce d:
                    ok = s.SendKeychron(Keychron.SetDebounce((byte)Math.Clamp(d.Type, 0, 255), (byte)Math.Clamp(d.Milliseconds, 0, 255)), Keychron.SetDebounceSub);
                    break;
                case KeychronChange.SnapClick c when Enum.IsDefined(typeof(Keychron.SnapClickType), (byte)Math.Clamp(c.Type, 0, 255)):
                    ok = s.SendKeychron(Keychron.SetSnapClick(c.Index, new[] { new Keychron.SnapClick((Keychron.SnapClickType)(byte)c.Type, (byte)Math.Clamp(c.First, 0, 255), (byte)Math.Clamp(c.Second, 0, 255)) }),
                                        Keychron.SetSnapClickSub, Keychron.SaveSnapClick());
                    break;
                case KeychronChange.LowPower p when new Keychron.LowPower(p.BacklightSeconds, p.SleepSeconds).IsAcceptable:
                    ok = s.SendKeychron(Keychron.SetLowPower(new Keychron.LowPower(p.BacklightSeconds, p.SleepSeconds)), Keychron.SetLowPowerSub);
                    break;
                default: ok = false; break;
            }
            if (ok) written++; else problems++;
        }
        return (written, problems);
    }

    /// <summary>
    /// One lighting or settings value, written so that it reads back as asked. The keyboard rescales some values a little on the way in, so a range is tried a step at a time (as
    /// the Mac does) until it reads back right; if none does, the plain value is written and the read-back at the end says how close it came.
    /// </summary>
    public static bool SettleAndWrite(ViaSession s, ViaMenu control, int value)
    {
        if (control.Kind == ViaMenuKind.Range)
        {
            for (var attempt = value; attempt <= value + 12 && attempt <= control.RangeHigh; attempt++)
            {
                var (ok, now) = s.WriteMenuValue(control, attempt);
                if (!ok) return false;
                if (now == value) return true;
            }
        }
        return s.WriteMenuValue(control, value).Ok;
    }
}
