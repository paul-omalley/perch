namespace Perch.Logitech.Core;

/// <summary>What an <see cref="Diverts.Apply"/> did: the controls handed back (so a press still held can be released) and whether any request went unanswered.</summary>
public sealed record DivertOutcome(IReadOnlyList<int> HandedBack, bool Failed)
{
    public static readonly DivertOutcome Nothing = new(Array.Empty<int>(), false);
}

/// <summary>What Perch wants to take over on one device right now.</summary>
public sealed record DivertWanted(IReadOnlyDictionary<int, bool> Controls, bool Thumb);

/// <summary>
/// "Diverting" a control makes the device report it to Perch instead of doing its own thing. Only controls that have a binding are
/// taken over; the rest are left strictly alone, and everything is handed back when Perch stops or pauses.
/// </summary>
public static class Diverts
{
    /// <summary>True for physical divertable controls (virtual controls such as MX4 0xD7 are never taken over).</summary>
    public static bool MayTakeOver(ControlInfo c) => c.Divertable && !c.IsVirtual && !LogitechControls.IsThumbStep(c.Cid);

    /// <summary>
    /// Which controls to take over: every physical control the device can divert that <paramref name="isBound"/> says has a binding that does
    /// something here, plus the thumb wheel while either of its steps is bound. Raw movement is never requested (see the notes).
    /// </summary>
    public static DivertWanted Wanted(DeviceState s, Func<int, bool> isBound)
    {
        var controls = new Dictionary<int, bool>();
        foreach (var c in s.Controls.Values)
            if (MayTakeOver(c) && isBound(c.Cid)) controls[c.Cid] = false;
        var thumb = s.Status.HasThumbWheel && (isBound(LogitechControls.ThumbLeft) || isBound(LogitechControls.ThumbRight));
        return new DivertWanted(controls, thumb);
    }

    /// <summary>REPROG_CONTROLS_V4 setControlReporting: flags bit 0 is "divert", bit 1 "apply that", bit 4 "also report raw movement", bit 5 "apply that".</summary>
    public static int[] ReportingParameters(int cid, bool divert, bool raw)
    {
        var flags = 0x02 | (divert ? 0x01 : 0);
        if (raw) flags |= 0x20 | (divert ? 0x10 : 0);
        return new[] { cid >> 8, cid & 0xFF, flags, cid >> 8, cid & 0xFF };
    }

    private static async Task<bool> SetReporting(HidppDevice dev, byte rIdx, int cid, bool divert, bool raw) =>
        await dev.Request(rIdx, 3, Hidpp.Bytes(ReportingParameters(cid, divert, raw))).ConfigureAwait(false) != null;

    /// <summary>Bring the device in line with what is wanted: take over what is newly bound, hand back what no longer is. Writes nothing when nothing changed.</summary>
    /// <param name="invertThumb">The stored thumb wheel direction, kept when the thumb wheel is taken over or handed back.</param>
    /// <param name="otherSoftwareRunning">Logi Options+ or G HUB is running: do not clear takeovers they may have made.</param>
    public static async Task<DivertOutcome> Apply(HidppDevice dev, DivertWanted wanted, bool? invertThumb, bool otherSoftwareRunning)
    {
        if (!dev.S.Ready) return DivertOutcome.Nothing;
        var rIdx = await dev.FeatureIndex(FeatureId.ReprogControls).ConfigureAwait(false);
        if (rIdx == null) return DivertOutcome.Nothing;
        var handedBack = new List<int>();
        var failed = false;

        // The thumb wheel is taken over only while a direction of it is bound.
        if (wanted.Thumb != dev.S.ThumbDiverted && dev.S.Status.HasThumbWheel)
            await SettingsApplier.SetThumbWheel(dev, wanted.Thumb, invertThumb).ConfigureAwait(false);

        // Perch replaces the vendor's app, so a control left taken over by it (it keeps its settings on the device) is cleared
        // unless it is wanted. Skipped while that software is running, since it would only take them again.
        if (!otherSoftwareRunning)
        {
            foreach (var c in dev.S.Controls.Values.ToList())
            {
                if (!MayTakeOver(c) || wanted.Controls.ContainsKey(c.Cid) || dev.S.Applied.ContainsKey(c.Cid) || dev.S.Attempted.ContainsKey(c.Cid) || dev.S.Cleared.Contains(c.Cid)) continue;
                dev.S.Cleared.Add(c.Cid);
                var state = await dev.Request(rIdx.Value, 2, new[] { (byte)(c.Cid >> 8), (byte)(c.Cid & 0xFF) }).ConfigureAwait(false);
                if (state is { Length: > 6 } && (state[6] & 0x01) != 0 && await SetReporting(dev, rIdx.Value, c.Cid, false, false).ConfigureAwait(false))
                    dev.Log($"control 0x{c.Cid:X4} was taken over by another program; cleared");
            }
        }

        // Hand back what is no longer wanted, including anything whose takeover was sent but never acknowledged.
        foreach (var cid in dev.S.Applied.Keys.Union(dev.S.Attempted.Keys).ToList())
        {
            if (wanted.Controls.ContainsKey(cid)) continue;
            var raw = dev.S.Applied.TryGetValue(cid, out var r1) ? r1 : dev.S.Attempted.GetValueOrDefault(cid);
            if (await SetReporting(dev, rIdx.Value, cid, false, raw).ConfigureAwait(false))
            {
                dev.S.Applied.Remove(cid);
                dev.S.Attempted.Remove(cid);
                handedBack.Add(cid);
                dev.Log($"control 0x{cid:X4} handed back");
            }
            else failed = true;
        }
        foreach (var (cid, raw) in wanted.Controls)
        {
            if (dev.S.Applied.TryGetValue(cid, out var have) && have == raw) continue;
            dev.S.Attempted[cid] = raw;                            // sent now; if the answer is lost it may still have landed
            if (await SetReporting(dev, rIdx.Value, cid, true, raw).ConfigureAwait(false))
            {
                dev.S.Applied[cid] = raw;
                // Read it back, so the log shows the device really accepted it.
                var check = await dev.Request(rIdx.Value, 2, new[] { (byte)(cid >> 8), (byte)(cid & 0xFF) }).ConfigureAwait(false);
                var on = check is { Length: > 6 } && (check[6] & 0x01) != 0;
                dev.Log($"control 0x{cid:X4} taken over{(raw ? " with movement" : "")} ({(on ? "confirmed" : "NOT confirmed")})");
            }
            else { failed = true; dev.Log($"could not take over control 0x{cid:X4}"); }
        }
        return new DivertOutcome(handedBack, failed);
    }

    /// <summary>
    /// Give back everything taken over, waiting for the device to acknowledge each one (retrying if it does not), within a time limit
    /// so a device that has gone to sleep cannot hold the app up on its way out. With <paramref name="restoreHostMode"/>, a gaming
    /// mouse Perch switched to host mode is put back on its own profile (the only other thing Perch changes that it puts back).
    /// </summary>
    public static async Task ReleaseAll(HidppDevice dev, bool restoreHostMode, Func<bool> expired, int tries = 5, int ackTimeoutMs = 250)
    {
        var rIdx = dev.S.Features.TryGetValue(FeatureId.ReprogControls, out var ri) ? (byte?)ri : null;
        if (rIdx != null)
        {
            var all = dev.S.Applied.Keys.Union(dev.S.Attempted.Keys).ToList();
            foreach (var cid in all)
            {
                var raw = dev.S.Applied.TryGetValue(cid, out var r0) ? r0 : dev.S.Attempted.GetValueOrDefault(cid);
                var parameters = Hidpp.Bytes(ReportingParameters(cid, false, raw));
                var acknowledged = false;
                for (var i = 0; i < tries && !acknowledged && !expired(); i++)
                    acknowledged = await dev.Request(rIdx.Value, 3, parameters, ackTimeoutMs).ConfigureAwait(false) != null;
                if (acknowledged) { dev.S.Applied.Remove(cid); dev.S.Attempted.Remove(cid); }
                else dev.Log($"did not confirm handing back control 0x{cid:X4}");
            }
        }
        if (dev.S.ThumbDiverted && dev.S.Features.TryGetValue(FeatureId.ThumbWheel, out var tIdx))
        {
            var parameters = new byte[] { 0, (byte)((dev.S.Status.InvertThumbWheel ?? false) ? 1 : 0) };
            var acknowledged = false;
            for (var i = 0; i < tries && !acknowledged && !expired(); i++)
                acknowledged = await dev.Request(tIdx, 2, parameters, ackTimeoutMs).ConfigureAwait(false) != null;
            if (acknowledged) dev.S.ThumbDiverted = false;
        }
        if (restoreHostMode && dev.S.HostModeByPerch && dev.S.Features.TryGetValue(FeatureId.OnboardProfiles, out var oIdx))
        {
            // A gaming mouse Perch put in host mode goes back to running its own profile.
            var acknowledged = false;
            for (var i = 0; i < tries && !acknowledged && !expired(); i++)
                acknowledged = await dev.Request(oIdx, 1, new byte[] { 1 }, ackTimeoutMs).ConfigureAwait(false) != null;
            if (acknowledged) dev.S.HostModeByPerch = false;
            // Back on its own profile: load it, and start from its default resolution step.
            if (dev.S.OnboardProfile is { } info)
            {
                var steps = new (int Function, byte[] Params)[]
                {
                    (3, new[] { (byte)(info.Sector >> 8), (byte)(info.Sector & 0xFF) }),
                    (0xC, new[] { (byte)info.DefaultStep }),
                };
                foreach (var (function, p) in steps)
                {
                    var done = false;
                    for (var i = 0; i < 4 && !done && !expired(); i++)
                        done = await dev.Request(oIdx, function, p, ackTimeoutMs).ConfigureAwait(false) != null;
                }
            }
        }
    }
}

/// <summary>The device's own reports of controls and the thumb wheel, turned into presses and releases.</summary>
public static class Notifications
{
    /// <summary>The controls currently held, from a diverted-buttons report (up to four, two bytes each). Zero ends the list.</summary>
    public static HashSet<int> HeldControls(byte[] r)
    {
        var now = new HashSet<int>();
        var i = 4;
        while (i + 1 < r.Length && now.Count < 4)
        {
            var cid = r[i] << 8 | r[i + 1];
            if (cid == 0) break;
            now.Add(cid);
            i += 2;
        }
        return now;
    }

    /// <summary>
    /// Compare the controls held now with those held before. Presses come first, then releases, each in order of control id; the state
    /// is updated to <paramref name="now"/>.
    /// </summary>
    public static List<(int Cid, bool Down)> Changes(HashSet<int> before, HashSet<int> now)
    {
        var list = new List<(int, bool)>();
        foreach (var cid in now.Except(before).OrderBy(c => c)) list.Add((cid, true));
        foreach (var cid in before.Except(now).OrderBy(c => c)) list.Add((cid, false));
        return list;
    }

    /// <summary>
    /// The thumb wheel reports small rotation amounts; every <see cref="LogitechControls.ThumbNotch"/> of them is one step left or right.
    /// Turning the other way starts the count again. Returns the steps to send, as control ids.
    /// </summary>
    public static List<int> ThumbSteps(DeviceState s, int rotation)
    {
        var steps = new List<int>();
        if (rotation == 0) return steps;
        if ((s.ThumbAccumulator > 0) != (rotation > 0)) s.ThumbAccumulator = 0;      // turned the other way
        s.ThumbAccumulator += rotation;
        while (Math.Abs(s.ThumbAccumulator) >= LogitechControls.ThumbNotch)
        {
            var right = s.ThumbAccumulator > 0;
            s.ThumbAccumulator += right ? -LogitechControls.ThumbNotch : LogitechControls.ThumbNotch;
            steps.Add(right ? LogitechControls.ThumbRight : LogitechControls.ThumbLeft);
        }
        return steps;
    }
}
