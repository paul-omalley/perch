namespace Perch.Logitech.Core;

/// <summary>
/// Reads what the device reports: battery, resolution, wheel behaviour, haptics, and on gaming mice the extended resolution, report
/// rate, adjustable triggers and onboard-profile mode. Read only. A device that stops answering (asleep) ends the read early and
/// keeps what was known before.
/// </summary>
public static class StatusReader
{
    public static async Task Read(HidppDevice dev)
    {
        var st = dev.S.Status.Clone();
        var answered = false;
        bool Dead() => dev.FailStreak >= 2;

        // Unified battery: percent, level, charging. Older devices have the plain battery feature instead.
        var battery = await dev.Call(FeatureId.UnifiedBattery, 1).ConfigureAwait(false);
        if (battery is { Length: >= 7 })
        {
            answered = true;
            st.BatteryPercent = battery[4];
            st.Charging = battery[6] is 1 or 2 or 3;
        }
        else if (dev.S.Absent.Contains(FeatureId.UnifiedBattery) && await dev.Call(FeatureId.Battery, 0).ConfigureAwait(false) is { Length: >= 7 } old)
        {
            answered = true;
            st.BatteryPercent = old[4];
            st.Charging = old[6] is >= 1 and <= 4;          // recharging, almost full, full, slow recharge
        }

        if (!Dead() && await dev.FeatureIndex(FeatureId.AdjustableDpi).ConfigureAwait(false) != null)
        {
            st.HasDpi = true;
            if (await dev.Call(FeatureId.AdjustableDpi, 2, 0).ConfigureAwait(false) is { Length: >= 7 } r) { answered = true; st.Dpi = r[5] << 8 | r[6]; }
            if (st.DpiChoices.Count == 0)
            {
                st.DpiChoices = await ReadDpiChoices(dev, FeatureId.AdjustableDpi, 1, 1).ConfigureAwait(false);
                ApplyChoiceRange(dev, st);
            }
        }
        if (!Dead() && await dev.Call(FeatureId.SmartShiftEnhanced, 1).ConfigureAwait(false) is { } sse && HidppSmartShiftState.ParseEnhanced(HidppReplies.Payload(sse)) is { } enhanced)
        {
            answered = true;
            st.HasSmartShift = true;
            st.HasSmartShiftEnhanced = true;
            st.WheelMode = enhanced.Mode;
            st.SmartShiftThreshold = enhanced.AutoDisengage;
            st.SmartShiftTorque = enhanced.Torque;
            if (st.SmartShiftCapabilities == null && await dev.Call(FeatureId.SmartShiftEnhanced, 0).ConfigureAwait(false) is { } ssc)
                st.SmartShiftCapabilities = HidppSmartShiftCapabilities.Parse(HidppReplies.Payload(ssc));
        }
        else if (!Dead() && dev.S.Absent.Contains(FeatureId.SmartShiftEnhanced) && await dev.Call(FeatureId.SmartShift, 0).ConfigureAwait(false) is { Length: >= 6 } ss)
        {
            answered = true;
            st.HasSmartShift = true;
            st.WheelMode = ss[4] == 1 ? WheelStyle.FreeSpin : WheelStyle.Ratchet;
            st.SmartShiftThreshold = ss[5];
        }
        if (!Dead() && await dev.Call(FeatureId.HiResWheel, 1).ConfigureAwait(false) is { Length: >= 5 } wheel)
        {
            answered = true;
            st.HasHiResWheel = true;
            st.InvertScroll = (wheel[4] & 0x04) != 0;       // bit 2 inverts
            st.HiResWheelOn = (wheel[4] & 0x02) != 0;       // bit 1: resolution (read only here; Perch changes bit 2 and nothing else)
            st.WheelDiverted = (wheel[4] & 0x01) != 0;      // bit 0: target
        }
        if (!Dead() && await dev.Call(FeatureId.ThumbWheel, 1).ConfigureAwait(false) is { } thumb && HidppThumbWheelStatus.Parse(HidppReplies.Payload(thumb)) is { } tw)
        {
            answered = true;
            st.HasThumbWheel = true;
            st.InvertThumbWheel = tw.Inverted;              // flags bit 0 only (bits 1/2 are touch/proximity)
        }
        if (!Dead() && await dev.Call(FeatureId.Haptics, 1).ConfigureAwait(false) is { } hap && HidppHapticConfig.Parse(HidppReplies.Payload(hap)) is { } hc)
        {
            answered = true;
            st.HasHaptics = true;
            st.HapticsEnabled = hc.Enabled;
            st.HapticPowerSave = hc.PowerSave;
            st.HapticLevel = hc.Level;
            if (st.HapticCapabilities == null && await dev.Call(FeatureId.Haptics, 0).ConfigureAwait(false) is { } hapCaps)
                st.HapticCapabilities = HidppHapticCapabilities.Parse(HidppReplies.Payload(hapCaps));
        }
        if (!Dead() && await dev.FeatureIndex(FeatureId.ForceSensingButton).ConfigureAwait(false) != null)
        {
            st.HasForceButton = true;
            if (st.ForceButtonCapabilities == null && await dev.Call(FeatureId.ForceSensingButton, 1, 0).ConfigureAwait(false) is { } fc)
                st.ForceButtonCapabilities = HidppForceButtonCapabilities.Parse(HidppReplies.Payload(fc));
            if (await dev.Call(FeatureId.ForceSensingButton, 2, 0).ConfigureAwait(false) is { } cfg && HidppForceButtonConfig.Parse(HidppReplies.Payload(cfg)) is { } fcfg)
            {
                answered = true;
                st.ForceButtonForce = fcfg.Force;
            }
        }
        if (!Dead() && st.EasySwitch == null && await dev.Call(FeatureId.ChangeHost, 0).ConfigureAwait(false) is { } ch && HidppHostSummary.Parse(HidppReplies.Payload(ch)) is { } summary)
        {
            var entries = new List<HidppHostEntry>();
            var names = new Dictionary<int, string>();
            if (await dev.FeatureIndex(FeatureId.HostsInfo).ConfigureAwait(false) != null)
            {
                for (var i = 0; i < Math.Min(summary.Count, 6); i++)
                {
                    if (await dev.Call(FeatureId.HostsInfo, 1, i).ConfigureAwait(false) is { } hr && HidppHostEntry.Parse(HidppReplies.Payload(hr)) is { } entry)
                    {
                        entries.Add(entry);
                        var offsets = EasySwitchStatus.NameOffsets(entry.NameLength);
                        if (offsets.Length > 0)
                        {
                            var pages = new List<byte[]>();
                            foreach (var off in offsets)
                            {
                                if (await dev.Call(FeatureId.HostsInfo, 3, i, off).ConfigureAwait(false) is { } pr)
                                    pages.Add(HidppReplies.Payload(pr).ToArray());
                            }
                            if (HidppHostName.Assemble(pages, entry.NameLength) is { } name) names[i] = name;
                        }
                    }
                }
            }
            st.EasySwitch = EasySwitchStatus.Make(summary, entries, names);
        }
        if (!Dead()) answered |= await ReadGaming(dev, st).ConfigureAwait(false);
        if (st.Firmware == null && !Dead() && answered) st.Firmware = await Discovery.ReadFirmware(dev).ConfigureAwait(false);

        st.Asleep = !answered && dev.FailStreak > 0;
        dev.S.Status = st;
    }

    private static void ApplyChoiceRange(HidppDevice dev, LogitechStatus st)
    {
        if (st.DpiChoices.Count == 0) return;
        st.DpiMin = st.DpiChoices[0];
        st.DpiMax = st.DpiChoices[^1];
        st.DpiStep = DpiList.SmallestStep(st.DpiChoices);
        dev.Log($"supports {st.DpiChoices.Count} resolutions, {st.DpiMin} to {st.DpiMax} DPI ({DpiList.DescribeSteps(st.DpiChoices)})");
    }

    /// <summary>
    /// The resolutions a mouse supports, read from the mouse. It describes them over several replies (pages), each asked for as
    /// sensor, direction (0 is x), page number; the description ends in zero.
    /// </summary>
    public static async Task<IReadOnlyList<int>> ReadDpiChoices(HidppDevice dev, ushort feature, int function, int skipping)
    {
        var bytes = new List<byte>();
        for (var page = 0; page < 32; page++)
        {
            var r = await dev.Call(feature, function, 0, 0, page).ConfigureAwait(false);
            if (r == null || r.Length <= 4 + skipping) break;
            bytes.AddRange(r.Skip(4 + skipping));
            if (bytes.Count >= 2 && bytes[^2] == 0 && bytes[^1] == 0) break;
        }
        var list = DpiList.Values(bytes);
        return list.Count > 20_000 ? Array.Empty<int>() : list;     // an absurd answer is not a list
    }

    /// <summary>The features of Logitech gaming mice: extended resolution, report rate, adjustable triggers and the onboard profile memory.</summary>
    private static async Task<bool> ReadGaming(HidppDevice dev, LogitechStatus st)
    {
        var answered = false;
        if (await dev.FeatureIndex(FeatureId.ExtendedDpi).ConfigureAwait(false) != null)
        {
            // Reply: sensor, x (current, default), y (current, default), lift-off distance.
            st.HasDpi = true; st.UsesExtendedDpi = true;
            if (st.DpiChoices.Count == 0)
            {
                st.DpiMin = 100; st.DpiMax = 32000; st.DpiStep = 50;
                st.DpiChoices = await ReadDpiChoices(dev, FeatureId.ExtendedDpi, 2, 3).ConfigureAwait(false);
                ApplyChoiceRange(dev, st);
            }
            if (await dev.Call(FeatureId.ExtendedDpi, 5, 0).ConfigureAwait(false) is { Length: >= 14 } r)
            {
                answered = true;
                st.Dpi = r[5] << 8 | r[6];
                st.Lod = r[13];
            }
        }
        if (await dev.FeatureIndex(FeatureId.ReportRate).ConfigureAwait(false) != null)
        {
            st.HasReportRate = true;
            if (st.ReportRateChoices.Count == 0 && await dev.Call(FeatureId.ReportRate, 1).ConfigureAwait(false) is { Length: >= 6 } flagsReply)
            {
                var flags = flagsReply[4] << 8 | flagsReply[5];
                st.ReportRateChoices = Enumerable.Range(0, 7).Where(i => (flags >> i & 1) == 1).ToArray();
            }
            if (await dev.Call(FeatureId.ReportRate, 2).ConfigureAwait(false) is { Length: >= 5 } rate) { answered = true; st.ReportRateIndex = rate[4]; }
        }
        if (await dev.FeatureIndex(FeatureId.AnalogButtons).ConfigureAwait(false) != null
            && await dev.Call(FeatureId.AnalogButtons, 0).ConfigureAwait(false) is { Length: >= 9 } caps)
        {
            // Capabilities: flags, button count, then the largest actuation, rapid-trigger and haptics values, each times 4.
            answered = true;
            st.HasAnalogButtons = true;
            st.AnalogMax = new AnalogRange(caps[6] >> 2, caps[7] >> 2, caps[8] >> 2);
            st.AnalogButtons = new List<AnalogButton>();
            for (var i = 0; i < Math.Min((int)caps[5], 2); i++)       // the firmware reports three; only left and right are the user's
            {
                if (await dev.Call(FeatureId.AnalogButtons, 2, i).ConfigureAwait(false) is { Length: >= 8 } b)
                    st.AnalogButtons.Add(new AnalogButton(b[5] >> 2, b[6] >> 2, b[7] >> 2));
            }
        }
        if (await dev.FeatureIndex(FeatureId.OnboardProfiles).ConfigureAwait(false) != null)
        {
            st.HasOnboardProfiles = true;
            if (await dev.Call(FeatureId.OnboardProfiles, 2).ConfigureAwait(false) is { Length: >= 5 } mode) { answered = true; st.RunsOnboard = mode[4] == 1; }     // 1 onboard, 2 host
            if (await dev.Call(FeatureId.OnboardProfiles, 0).ConfigureAwait(false) is { Length: >= 6 } describe) st.OnboardFormat = describe[5];
            if (st.OnboardFormat == 8 && dev.S.OnboardProfile == null) dev.S.OnboardProfile = await OnboardMemory.ProfileInfo(dev).ConfigureAwait(false);
        }
        return answered;
    }
}
