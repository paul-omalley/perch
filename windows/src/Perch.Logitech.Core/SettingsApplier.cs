namespace Perch.Logitech.Core;

/// <summary>
/// Writes the settings the person has chosen to a device, group by group, and reads each back so the log shows what stuck. This is
/// the Mac's <c>applySettings</c>, narrowed: only the groups asked for are written, and when a device is first met
/// (<paramref name="onArrival"/>) a group is skipped if the device already has the wanted value, so nothing is rewritten for nothing.
/// A value that is not chosen (null) is never written.
/// </summary>
public static class SettingsApplier
{
    /// <param name="dev">The device, with its status read.</param>
    /// <param name="s">The settings stored for the device's kind.</param>
    /// <param name="groups">What to write. A change passes the groups that changed; arrival passes everything that is stored.</param>
    /// <param name="onArrival">True when the device has just been found or has reconnected.</param>
    /// <param name="systemScrollIsNatural">Windows has no natural-scrolling switch, so this is false in practice.</param>
    public static async Task Apply(HidppDevice dev, DeviceSettingsDto s, SettingGroups groups, bool onArrival, bool systemScrollIsNatural = false)
    {
        var st = dev.S.Status;
        await ApplyGaming(dev, s, groups, onArrival).ConfigureAwait(false);

        if (groups.HasFlag(SettingGroups.Resolution) && s.Dpi is { } dpi && st.HasDpi && !st.UsesExtendedDpi)
        {
            var clamped = DpiList.Nearest(dpi, st.DpiChoices) ?? Math.Min(Math.Max(dpi, st.DpiMin), st.DpiMax);
            if (!(onArrival && st.Dpi == clamped))
            {
                await dev.Call(FeatureId.AdjustableDpi, 3, 0, clamped >> 8, clamped & 0xFF).ConfigureAwait(false);
                if (await dev.Call(FeatureId.AdjustableDpi, 2, 0).ConfigureAwait(false) is { Length: >= 7 } r)
                {
                    st.Dpi = r[5] << 8 | r[6];
                    dev.Log($"resolution set to {clamped}, reads back {st.Dpi}");
                }
            }
        }

        if (groups.HasFlag(SettingGroups.Wheel) && st.HasSmartShift && (s.WheelMode != null || s.SmartShift != null || s.SmartShiftThreshold != null || s.ScrollForce != null))
        {
            var feature = st.HasSmartShiftEnhanced ? SmartShiftFeature.Enhanced : SmartShiftFeature.Basic;
            var current = new HidppSmartShiftState(st.WheelMode ?? WheelStyle.Ratchet, st.SmartShiftThreshold ?? 10, st.SmartShiftTorque);
            var plans = SmartShiftWrite.Plan(feature, current, s, st.SmartShiftCapabilities);
            if (plans.Count > 0)
            {
                var fid = feature == SmartShiftFeature.Enhanced ? FeatureId.SmartShiftEnhanced : FeatureId.SmartShift;
                var fn = feature == SmartShiftFeature.Enhanced ? 2 : 1;
                foreach (var p in plans)
                    await dev.Call(fid, fn, p.Select(b => (int)b).ToArray()).ConfigureAwait(false);
                var back = await dev.Call(fid, feature == SmartShiftFeature.Enhanced ? 1 : 0).ConfigureAwait(false);
                if (back != null)
                {
                    var parsed = feature == SmartShiftFeature.Enhanced
                        ? HidppSmartShiftState.ParseEnhanced(HidppReplies.Payload(back))
                        : HidppSmartShiftState.ParseBasic(HidppReplies.Payload(back));
                    if (parsed is { } next)
                    {
                        st.WheelMode = next.Mode;
                        st.SmartShiftThreshold = next.AutoDisengage;
                        st.SmartShiftTorque = next.Torque;
                        dev.Log($"wheel set, reads back mode {next.Mode} threshold {next.AutoDisengage}{(next.Torque is { } tq ? $" torque {tq}" : "")}");
                    }
                }
            }
        }

        // The wheel's direction: a chosen direction is worked out against the system's setting; otherwise the plain "reverse" switch.
        if (groups.HasFlag(SettingGroups.ScrollDirection) && st.HasHiResWheel)
        {
            var wantInvert = s.InvertScroll;
            if (s.ScrollDirection is { } pref && pref != ScrollDirectionPreference.FollowSystem)
                wantInvert = ScrollDirectionPreference.NeedsFlip(pref, systemScrollIsNatural);
            if (wantInvert is { } invert && await dev.Call(FeatureId.HiResWheel, 1).ConfigureAwait(false) is { Length: >= 5 } r)
            {
                var mode = invert ? r[4] | 0x04 : r[4] & ~0x04;
                if (!(onArrival && mode == r[4]))
                {
                    await dev.Call(FeatureId.HiResWheel, 2, mode).ConfigureAwait(false);
                    if (await dev.Call(FeatureId.HiResWheel, 1).ConfigureAwait(false) is { Length: >= 5 } back)
                    {
                        st.InvertScroll = (back[4] & 0x04) != 0;
                        dev.Log($"scroll direction inverted = {invert}, reads back {st.InvertScroll}");
                    }
                }
            }
        }

        if (groups.HasFlag(SettingGroups.ThumbWheel) && s.InvertThumbWheel is { } invertThumb && st.HasThumbWheel
            && !(onArrival && st.InvertThumbWheel == invertThumb))
            await SetThumbWheel(dev, dev.S.ThumbDiverted, invertThumb).ConfigureAwait(false);

        if (groups.HasFlag(SettingGroups.Haptics) && st.HasHaptics && (s.HapticsEnabled != null || s.HapticPowerSave != null || s.HapticLevel != null))
        {
            var canSavePower = st.HapticCapabilities?.PowerSaveSupported == true;
            var enabled = s.HapticsEnabled ?? st.HapticsEnabled ?? true;
            var powerSave = canSavePower ? (s.HapticPowerSave ?? st.HapticPowerSave ?? false) : (st.HapticPowerSave ?? false);
            var level = Math.Clamp(s.HapticLevel ?? st.HapticLevel ?? 60, 0, 100);
            if (!(onArrival && st.HapticsEnabled == enabled && st.HapticPowerSave == powerSave && st.HapticLevel == level))
            {
                var w = HidppHapticConfig.WriteParams(enabled, powerSave, level);
                await dev.Call(FeatureId.Haptics, 2, w[0], w[1]).ConfigureAwait(false);
                if (await dev.Call(FeatureId.Haptics, 1).ConfigureAwait(false) is { } r && HidppHapticConfig.Parse(HidppReplies.Payload(r)) is { } back)
                {
                    st.HapticsEnabled = back.Enabled;
                    st.HapticPowerSave = back.PowerSave;
                    st.HapticLevel = back.Level;
                    dev.Log($"haptics {(enabled ? "on" : "off")} level {level} powerSave={powerSave}, reads back {back.Enabled} / {back.Level} (powerSave={back.PowerSave})");
                }
            }
        }

        if (groups.HasFlag(SettingGroups.PanelPress) && st.HasForceButton && PanelPress.MayWrite(st.ForceButtonCapabilities)
            && PanelPress.Parse(s.PanelPress) is { } pressLevel && st.ForceButtonCapabilities is { } fcaps)
        {
            var targetForce = PanelPress.Force(pressLevel, fcaps);
            if (!(onArrival && st.ForceButtonForce == targetForce))
            {
                var p = PanelPress.WriteParams(fcaps.Button, targetForce);
                await dev.Call(FeatureId.ForceSensingButton, 3, p.Select(b => (int)b).ToArray()).ConfigureAwait(false);
                if (await dev.Call(FeatureId.ForceSensingButton, 2, fcaps.Button).ConfigureAwait(false) is { } back
                    && HidppForceButtonConfig.Parse(HidppReplies.Payload(back)) is { } cfg)
                {
                    st.ForceButtonForce = cfg.Force;
                    dev.Log($"panel press set to {pressLevel} ({targetForce}), reads back {cfg.Force}");
                }
            }
        }
    }

    /// <summary>
    /// Settings for gaming mice. The mode comes first: while a mouse runs its own stored profile, the host-side settings would be
    /// ignored (or fight it), so they are left alone. Returns false when the host-side settings were not applied for that reason.
    /// </summary>
    private static async Task<bool> ApplyGaming(HidppDevice dev, DeviceSettingsDto s, SettingGroups groups, bool onArrival)
    {
        var st = dev.S.Status;

        // Mode first. A gaming mouse in onboard mode ignores the host's resolution, rate and trigger settings (they snap back), so
        // Perch switches it to host mode before applying them.
        if (st.HasOnboardProfiles && groups.HasFlag(SettingGroups.Mode) && s.RunOnMouse is { } onMouse)
        {
            var before = st.RunsOnboard;
            var switched = before != onMouse;
            if (switched)
            {
                await dev.Call(FeatureId.OnboardProfiles, 1, onMouse ? 1 : 2).ConfigureAwait(false);
                await dev.Line.Delay(300).ConfigureAwait(false);
            }
            if (await dev.Call(FeatureId.OnboardProfiles, 2).ConfigureAwait(false) is { Length: >= 5 } r)
            {
                st.RunsOnboard = r[4] == 1;
                // The Mac's rule: a mouse found in host mode when the person has chosen "Perch in charge" goes back to its own profile on
                // exit, even if a run that crashed left it there.
                if (r[4] != 1 && !onMouse) dev.S.HostModeByPerch = true;
                if (r[4] == 1) dev.S.HostModeByPerch = false;
                dev.Log($"mode {(onMouse ? "onboard (its own profile)" : "host (Perch)")}, reads back {(r[4] == 1 ? "onboard" : "host")}");
            }
            if (st.RunsOnboard == true && onMouse && (switched || !onArrival)) await OnboardMemory.ActivateProfile(dev).ConfigureAwait(false);
        }
        if (s.RunOnMouse == true || st.RunsOnboard == true)
        {
            if ((groups & (SettingGroups.Resolution | SettingGroups.ReportRate | SettingGroups.Triggers)) != 0 && st.HasOnboardProfiles && st.RunsOnboard == true)
                dev.Log("running its own profile, so resolution, report rate and trigger settings are left alone");
            return false;
        }

        if (groups.HasFlag(SettingGroups.Resolution) && st.UsesExtendedDpi && (s.Dpi != null || s.LiftOffDistance != null))
        {
            var wanted = s.Dpi ?? st.Dpi ?? 800;
            var x = DpiList.Nearest(wanted, st.DpiChoices) ?? Math.Min(Math.Max(wanted, 100), 32000);
            var lod = Math.Clamp(s.LiftOffDistance ?? st.Lod ?? 2, 0, 255);
            if (!(onArrival && st.Dpi == x && st.Lod == lod))
            {
                await dev.Call(FeatureId.ExtendedDpi, 6, 0, x >> 8, x & 0xFF, x >> 8, x & 0xFF, lod).ConfigureAwait(false);
                if (await dev.Call(FeatureId.ExtendedDpi, 5, 0).ConfigureAwait(false) is { Length: >= 14 } r)
                {
                    st.Dpi = r[5] << 8 | r[6];
                    st.Lod = r[13];
                    dev.Log($"resolution set to {x}, reads back {st.Dpi}");
                }
            }
        }

        if (groups.HasFlag(SettingGroups.ReportRate) && s.ReportRate is { } rate && st.HasReportRate && st.ReportRateChoices.Contains(rate)
            && !(onArrival && st.ReportRateIndex == rate))
        {
            await dev.Call(FeatureId.ReportRate, 3, rate).ConfigureAwait(false);
            if (await dev.Call(FeatureId.ReportRate, 2).ConfigureAwait(false) is { Length: >= 5 } r)
            {
                st.ReportRateIndex = r[4];
                dev.Log($"report rate set to {SettingsText.Hertz(rate)}, reads back {SettingsText.Hertz(r[4])}");
            }
        }

        if (groups.HasFlag(SettingGroups.Triggers) && st.HasAnalogButtons)
        {
            for (var i = 0; i < Math.Min(st.AnalogButtons.Count, 2); i++)
            {
                int? act = Pick(s.TriggerActuation, i), rt = Pick(s.TriggerRapid, i), hap = Pick(s.TriggerHaptics, i);
                if (act == null && rt == null && hap == null) continue;
                if (await dev.Call(FeatureId.AnalogButtons, 2, i).ConfigureAwait(false) is not { Length: >= 8 } cur) continue;
                // Values are held in the top six bits; the low bit of the rapid-trigger byte belongs to the firmware and is kept as it is.
                var wireAct = act is { } a ? Math.Min(Math.Max(a, 1), st.AnalogMax.Actuation) << 2 : cur[5];
                var wireRt = rt is { } t ? (Math.Min(Math.Max(t, 1), st.AnalogMax.RapidTrigger) << 2) | (cur[6] & 0x01) : cur[6];
                var wireHap = hap is { } h ? Math.Min(Math.Max(h, 0), st.AnalogMax.Haptics) << 2 : cur[7];
                if (wireAct == cur[5] && wireRt == cur[6] && wireHap == cur[7]) continue;          // an unchanged button is never rewritten
                await dev.Call(FeatureId.AnalogButtons, 1, i, wireAct, wireRt, wireHap).ConfigureAwait(false);
                if (await dev.Call(FeatureId.AnalogButtons, 2, i).ConfigureAwait(false) is { Length: >= 8 } back)
                {
                    st.AnalogButtons[i] = new AnalogButton(back[5] >> 2, back[6] >> 2, back[7] >> 2);
                    dev.Log($"{(i == 0 ? "left" : "right")} button actuation {back[5] >> 2}, rapid trigger {back[6] >> 2}, haptics {back[7] >> 2}");
                }
            }
        }
        return true;
    }

    private static int? Pick(List<int>? list, int i) => list != null && i >= 0 && i < list.Count ? list[i] : null;

    /// <summary>The thumb wheel: whether Perch gets its rotation (so it can be bound), and its direction.</summary>
    public static async Task SetThumbWheel(HidppDevice dev, bool divert, bool? invert)
    {
        var st = dev.S.Status;
        var currentInvert = invert ?? st.InvertThumbWheel ?? false;
        await dev.Call(FeatureId.ThumbWheel, 2, divert ? 1 : 0, currentInvert ? 1 : 0).ConfigureAwait(false);
        if (await dev.Call(FeatureId.ThumbWheel, 1).ConfigureAwait(false) is { Length: >= 6 } r)
        {
            dev.S.ThumbDiverted = r[4] != 0;
            st.InvertThumbWheel = (r[5] & 0x01) != 0;
            dev.Log($"thumb wheel diverted={divert} invert={currentInvert}, reads back {r[4]} / {r[5]}");
        }
    }
}
