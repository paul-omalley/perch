namespace Perch.Logitech.Core;

/// <summary>
/// How a device is reached. The Windows layer implements this over a receiver's HID++ channel; the tests implement it with a
/// simulated mouse. Everything that decides what to say to a device lives above this line, in this project, and is tested.
/// </summary>
public interface IHidppLine
{
    /// <summary>
    /// Send one HID++ 2.0 request to a feature index of the device and wait for its answer. Returns the whole answer report (byte 0 is
    /// the report id, parameters start at byte 4), or null on an error answer, a failed write or a timeout. Never blocks the caller's thread.
    /// </summary>
    Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs);

    Task Delay(int milliseconds);

    void Log(string text);
}

/// <summary>A remappable control as the device describes it (REPROG_CONTROLS_V4).</summary>
public sealed record ControlInfo(int Cid, byte Flags, byte Extra)
{
    /// <summary>Key flags: 0x10 is reprogrammable, 0x20 can be diverted, 0x80 is virtual (not a physical button).</summary>
    public bool Divertable => (Flags & 0x20) != 0;
    public bool Reprogrammable => (Flags & 0x10) != 0;
    public bool IsVirtual => (Flags & 0x80) != 0;
    /// <summary>Extended flags: 0x01 can report raw movement.</summary>
    public bool RawMovement => (Extra & 0x01) != 0;
}

/// <summary>Everything Perch has learned about one device, and what it has done to it.</summary>
public sealed class DeviceState
{
    public string Name = "";
    public string? Kind;
    /// <summary>Primary model ID reported by DeviceFwInfo (0x0003 fn0), if available.</summary>
    public int? ModelId;
    /// <summary>What the device says it is: 3 mouse, 5 trackball, 6 presenter and so on.</summary>
    public int? DeviceType;
    public Dictionary<ushort, byte> Features = new();
    /// <summary>Features the device said it does not have, so they are not asked about again.</summary>
    public HashSet<ushort> Absent = new();
    public Dictionary<int, ControlInfo> Controls = new();
    public HashSet<int> Down = new();
    /// <summary>Control id to whether raw movement was requested: what Perch has taken over and must give back.</summary>
    public Dictionary<int, bool> Applied = new();
    /// <summary>Control ids a takeover was sent for, acknowledged or not. A request whose answer was lost may still have landed, so these are handed back too.</summary>
    public Dictionary<int, bool> Attempted = new();
    /// <summary>Controls already checked for a takeover left by another program.</summary>
    public HashSet<int> Cleared = new();
    public LogitechStatus Status = new();
    public bool ThumbDiverted;
    /// <summary>Perch switched this gaming mouse to host mode, so it must put it back on the way out.</summary>
    public bool HostModeByPerch;
    /// <summary>The profile a gaming mouse runs on its own: which sector, and which resolution step it starts on.</summary>
    public (int Sector, int DefaultStep)? OnboardProfile;
    public int ThumbAccumulator;
    public bool Ready;
    /// <summary>A write to the mouse's own memory is running; the app must not close the link until it is done.</summary>
    public volatile bool Writing;

    /// <summary>A copy for another thread to look at (the page): collections are copied, the status is cloned. Retried if the owner changes it mid-copy.</summary>
    public DeviceState Copy()
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                return new DeviceState
                {
                    Name = Name, Kind = Kind, ModelId = ModelId, DeviceType = DeviceType, Ready = Ready, Writing = Writing,
                    Features = new Dictionary<ushort, byte>(Features), Absent = new HashSet<ushort>(Absent),
                    Controls = new Dictionary<int, ControlInfo>(Controls), Down = new HashSet<int>(Down),
                    Applied = new Dictionary<int, bool>(Applied), Attempted = new Dictionary<int, bool>(Attempted),
                    Cleared = new HashSet<int>(Cleared), Status = Status.Clone(), ThumbDiverted = ThumbDiverted,
                    HostModeByPerch = HostModeByPerch, OnboardProfile = OnboardProfile, ThumbAccumulator = ThumbAccumulator,
                };
            }
            catch (Exception e) when (attempt < 5 && e is InvalidOperationException or ArgumentException) { Thread.Sleep(2); }
        }
    }
}

/// <summary>One device and the way to talk to it. Calls are made one operation at a time per device by the caller.</summary>
public sealed class HidppDevice
{
    public const int DefaultTimeoutMs = 1000;

    public IHidppLine Line { get; }
    public DeviceState S { get; } = new();

    /// <summary>How many requests in a row went unanswered. A device that is asleep answers nothing, so readers stop early.</summary>
    public int FailStreak { get; private set; }

    public HidppDevice(IHidppLine line) { Line = line; }

    public string Name => S.Name.Length > 0 ? S.Name : "Logitech device";

    public void Log(string text) => Line.Log(text);

    /// <summary>One request to a feature index.</summary>
    public async Task<byte[]?> Request(byte featureIndex, int function, byte[]? parameters = null, int timeoutMs = DefaultTimeoutMs)
    {
        var r = await Line.Send(featureIndex, (byte)function, parameters ?? Array.Empty<byte>(), timeoutMs).ConfigureAwait(false);
        FailStreak = r == null ? FailStreak + 1 : 0;
        return r;
    }

    /// <summary>The device's index for a feature id, or null if it does not have the feature (or did not answer).</summary>
    public async Task<byte?> FeatureIndex(ushort id)
    {
        if (!HidppPolicy.MayLookUp(id))
        {
            Log($"policy refused lookup of forbidden feature 0x{id:X4}");
            return null;
        }
        if (S.Features.TryGetValue(id, out var known)) return known;
        if (S.Absent.Contains(id)) return null;
        var r = await Request(0, 0, new[] { (byte)(id >> 8), (byte)(id & 0xFF) }).ConfigureAwait(false);
        if (r == null || r.Length < 5) return null;                  // no answer: do not conclude the feature is absent
        if (r[4] == 0) { S.Absent.Add(id); return null; }
        S.Features[id] = r[4];
        return r[4];
    }

    public bool Has(ushort id) => S.Features.ContainsKey(id);

    /// <summary>One call to a feature by its id. Null if the device lacks the feature or does not answer.</summary>
    public async Task<byte[]?> Call(ushort feature, int function, params int[] parameters) =>
        await CallTimed(feature, function, DefaultTimeoutMs, parameters).ConfigureAwait(false);

    /// <summary>The same with a timeout of your choosing (not a params method, so it can never be mistaken for <see cref="Call"/>).</summary>
    public async Task<byte[]?> CallTimed(ushort feature, int function, int timeoutMs, int[] parameters)
    {
        if (!HidppPolicy.MayCall(new HidppCall(feature, (byte)function)))
        {
            Log($"policy refused call 0x{feature:X4} fn{function}");
            return null;
        }
        var idx = await FeatureIndex(feature).ConfigureAwait(false);
        if (idx == null) return null;
        return await Request(idx.Value, function, Hidpp.Bytes(parameters), timeoutMs).ConfigureAwait(false);
    }

    /// <summary>The same, retried a few times (the onboard memory is slow and the odd request is lost).</summary>
    public async Task<byte[]?> CallWithRetry(ushort feature, int function, int[] parameters, int tries = 3)
    {
        for (var i = 0; i < tries; i++)
        {
            var r = await CallTimed(feature, function, 1500, parameters).ConfigureAwait(false);
            if (r != null) return r;
        }
        return null;
    }

    /// <summary>
    /// Opt-in Desk KVM Easy-Switch host switch (ChangeHost 0x1814 fn1). Refuses when the opt-in flag is off,
    /// when the channel index is out of range, or when the target channel is not paired.
    /// </summary>
    public async Task<(bool Ok, string Message)> CallHostSwitch(int hostIndex, bool allowHostSwitch, int timeoutMs = 800)
    {
        if (!allowHostSwitch || !HidppPolicy.MayCall(HidppPolicy.OptInHostSwitch, allowHostSwitch: true))
        {
            Log("policy refused call 0x1814 fn1 (host switch not enabled)");
            return (false, "Easy-Switch host switching is turned off in Desk KVM settings.");
        }
        if (S.Status.EasySwitch is not { } es)
            return (false, $"{Name} does not report Easy-Switch channels.");
        if (hostIndex < 0 || hostIndex >= es.Count)
            return (false, $"Channel {hostIndex + 1} is out of range on {Name} (valid channels: 1 to {es.Count}).");
        var host = es.Hosts.FirstOrDefault(h => h.Index == hostIndex);
        if (host == null || !host.Paired)
            return (false, $"Channel {hostIndex + 1} is not paired on {Name}.");
        if (es.Current == hostIndex)
            return (true, $"{Name} is already on channel {hostIndex + 1}.");
        var idx = await FeatureIndex(0x1814).ConfigureAwait(false);
        if (idx == null)
            return (false, $"{Name} does not support Easy-Switch host switching.");
        _ = await Request(idx.Value, 1, new[] { (byte)hostIndex }, timeoutMs).ConfigureAwait(false);
        Log($"switched to Easy-Switch channel {hostIndex + 1}");
        return (true, $"Switched {Name} to channel {hostIndex + 1}.");
    }
}
