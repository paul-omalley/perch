using Perch.Logitech.Core;

namespace Perch.Logitech.Tests;

/// <summary>
/// A simulated Logitech device behind <see cref="IHidppLine"/>. It answers the way the Mac app's parsing expects (reply layouts as
/// read from the real mice) and remembers every request that changes something, so the tests can check what was written, and
/// that nothing was written when nothing should be.
/// </summary>
public sealed class SimMouse : IHidppLine
{
    public delegate byte[]? Handler(int function, byte[] p);

    private readonly Dictionary<byte, Handler> byIndex = new();
    public readonly Dictionary<ushort, byte> Index = new();
    public readonly List<string> Logs = new();
    /// <summary>Every request that changes the device: "feature function params".</summary>
    public readonly List<(ushort Feature, int Function, byte[] Params)> Writes = new();
    public readonly List<int> Played = new();
    private readonly Dictionary<byte, ushort> featureOf = new();
    private byte next = 1;

    /// <summary>How many pings fail before the device answers (a sleeping Spotlight).</summary>
    public int PingsToIgnore;
    public int Requests;
    public bool Silent;

    public string Name = "MX Master 3S";
    public byte DeviceType = 3;

    // State of the simulated features
    public int SmartMode = 2, SmartThreshold = 10, Dpi = 1000, ExtDpi = 800, Lod = 2, HiRes, ThumbReporting, ThumbInvert;
    public int HapticEnabled = 1, HapticLevel = 60, Battery = 82, Charging, RateIndex = 3, Mode = 1, CurrentSector = 1, DpiStep;
    public int[] Actuation = { 6, 6 }, Rapid = { 3, 3 }, TriggerHaptics = { 2, 2 };
    public readonly Dictionary<int, bool> Diverted = new();
    public readonly List<(int Cid, byte Flags, byte Extra)> Controls = new();
    public readonly Dictionary<int, byte[]> Memory = new();
    /// <summary>How many onboard writes to garble (a failing flash write).</summary>
    public int CorruptWrites;
    private int writeSector, writeLength, writePos; private byte[] writeBuffer = Array.Empty<byte>();
    /// <summary>How many chunk writes (function 7) were seen, for checking nothing is sent twice.</summary>
    public int ChunkWrites;

    public SimMouse() { AddRoot(); }

    public void Log(string text) => Logs.Add(text);
    public Task Delay(int milliseconds) => Task.CompletedTask;

    public Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs)
    {
        Requests++;
        if (Silent) return Task.FromResult<byte[]?>(null);
        byte[]? reply;
        if (featureIndex == 0) reply = Root(function, parameters);
        else if (byIndex.TryGetValue(featureIndex, out var h)) reply = h(function, parameters);
        else reply = null;
        if (reply == null) return Task.FromResult<byte[]?>(null);
        var r = new byte[20];
        r[0] = 0x11; r[2] = featureIndex; r[3] = (byte)(function << 4 | 1);
        for (var i = 0; i < reply.Length && 4 + i < 20; i++) r[4 + i] = reply[i];
        return Task.FromResult<byte[]?>(r);
    }

    private byte[]? Root(int function, byte[] p)
    {
        if (function == 1)
        {
            if (PingsToIgnore > 0) { PingsToIgnore--; return null; }
            return new byte[] { 4, 5, 0x5A };
        }
        if (function == 0)
        {
            var id = (ushort)(p[0] << 8 | p[1]);
            return Index.TryGetValue(id, out var idx) ? new byte[] { idx, 0, 0 } : new byte[] { 0, 0, 0 };
        }
        return null;
    }

    private byte Add(ushort id, Handler h)
    {
        var idx = next++;
        Index[id] = idx; byIndex[idx] = h; featureOf[idx] = id;
        return idx;
    }

    /// <summary>A handler that records what it changed.</summary>
    private Handler Recording(ushort id, Handler inner, params int[] writeFunctions) => (f, p) =>
    {
        if (writeFunctions.Contains(f)) Writes.Add((id, f, p.ToArray()));
        return inner(f, p);
    };

    private static byte[] B(params int[] v) => v.Select(x => (byte)x).ToArray();

    private void AddRoot() { }

    /// <summary>IFeatureSet: lists every feature the simulated device has, by index.</summary>
    private void AddFeatureSet() => Add(FeatureId.FeatureSet, (f, p) =>
    {
        if (f == 0) return B(next - 1);
        if (f != 1) return null;
        if (p[0] == 0) return B(0, 0, 0);
        return featureOf.TryGetValue(p[0], out var id) ? B(id >> 8, id & 0xFF, id == FeatureId.FirmwareVersion ? 0x20 : 0) : null;
    });

    // ------------------------------------------------------------------ the models

    public static SimMouse Mx3S()
    {
        var m = new SimMouse { Name = "MX Master 3S", DeviceType = 3 };
        m.AddName(); m.AddWireless(); m.AddBattery(); m.AddFirmware();
        m.Controls.AddRange(new[] { (0x50, (byte)0x00, (byte)0), (0x51, (byte)0x00, (byte)0), (0x52, (byte)0x30, (byte)0), (0x53, (byte)0x30, (byte)0),
                                    (0x56, (byte)0x30, (byte)0), (0xC3, (byte)0x30, (byte)1), (0xC4, (byte)0x30, (byte)0) });
        m.AddControls(); m.AddDpi(); m.AddSmartShift(); m.AddHiRes(); m.AddThumb(); m.AddFeatureSet();
        return m;
    }

    public static SimMouse MxMaster4()
    {
        var m = new SimMouse { Name = "MX Master 4", DeviceType = 3, SmartTorque = 75, HapticEnabled = 0x03, HapticLevel = 60, PanelForce = 100 };
        m.AddName(); m.AddWireless(); m.AddBattery(); m.AddFirmwareMx4();
        m.Controls.AddRange(new[] { (0x50, (byte)0x00, (byte)0), (0x51, (byte)0x00, (byte)0), (0x52, (byte)0x30, (byte)0), (0x53, (byte)0x30, (byte)0),
                                    (0x56, (byte)0x30, (byte)0), (0xC3, (byte)0x30, (byte)1), (0xC4, (byte)0x30, (byte)0),
                                    (0x1A0, (byte)0x30, (byte)0), (0xD7, (byte)0xA0, (byte)0) });
        m.AddControls(); m.AddDpi(); m.AddSmartShiftEnhanced(); m.AddHiRes(); m.AddThumb(); m.AddHapticsMx4(); m.AddForceButton(); m.AddEasySwitch(); m.AddFeatureSet();
        return m;
    }

    public int SmartTorque = 75;
    public int PanelForce = 100;

    private void AddFirmwareMx4() => Add(FeatureId.FirmwareVersion, (f, p) =>
    {
        if (f == 0) return B(2, 0, 0, 0, 0, 0, 0, 0xB0, 0x42, 0, 0, 0, 0);
        return p[0] == 0 ? B(0, 'R', 'B', 'M', 0x01, 0x02, 0x00, 0x03) : B(1, 'B', 'L', 'D', 0x01, 0x00, 0x00, 0x01);
    });

    private void AddSmartShiftEnhanced() => Add(FeatureId.SmartShiftEnhanced, Recording(FeatureId.SmartShiftEnhanced, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(0x01, 10, 75, 100);
            case 1: return B(SmartMode, SmartThreshold, SmartTorque);
            case 2: SmartMode = p[0]; SmartThreshold = p[1]; SmartTorque = p[2]; return B(p[0], p[1], p[2]);
            default: return null;
        }
    }, 2));

    private void AddHapticsMx4() => Add(FeatureId.Haptics, Recording(FeatureId.Haptics, (f, p) =>
    {
        switch (f)
        {
            case 0:
                uint mask = 0x0807_FFFFu;
                return B(0, 0x01, 0, 60, (int)(mask >> 24), (int)((mask >> 16) & 0xFF), (int)((mask >> 8) & 0xFF), (int)(mask & 0xFF));
            case 1: return B(HapticEnabled, HapticLevel);
            case 2: HapticEnabled = p[0]; HapticLevel = p[1]; return B(p[0], p[1]);
            case 4: Played.Add(p[0]); return B(0);
            default: return null;
        }
    }, 2, 4));

    private void AddForceButton() => Add(FeatureId.ForceSensingButton, Recording(FeatureId.ForceSensingButton, (f, p) =>
    {
        switch (f)
        {
            case 1: return B(0, 0x01, 0x00, 100, 0x00, 140, 0x00, 80, 2);
            case 2: return B(PanelForce >> 8, PanelForce & 0xFF, (int)(PanelForce * 2.5) >> 8, (int)(PanelForce * 2.5) & 0xFF);
            case 3: PanelForce = p[1] << 8 | p[2]; return B(p[0], p[1], p[2], p[3], p[4]);
            default: return null;
        }
    }, 3));

    private void AddEasySwitch()
    {
        Add(FeatureId.ChangeHost, (f, p) => f == 0 ? B(3, 0) : null);
        Add(FeatureId.HostsInfo, (f, p) =>
        {
            if (f == 1) return B(p[0], p[0] == 0 ? 1 : 0, p[0] == 0 ? 5 : 4, 0, p[0] == 0 ? 2 : 0);
            if (f == 3 && p[0] == 0) return B(0, 0, 'P', 'C');
            return null;
        });
    }

    public static SimMouse Spotlight2()
    {
        var m = new SimMouse { Name = "Spotlight 2", DeviceType = 6, Battery = 55 };
        m.AddName(); m.AddWireless(); m.AddBattery();
        m.Controls.AddRange(new[] { (0xD8, (byte)0x30, (byte)0), (0xD9, (byte)0x30, (byte)0), (0xDB, (byte)0x30, (byte)0), (0xFB, (byte)0x30, (byte)0) });
        m.AddControls(); m.AddHaptics(); m.AddFeatureSet();
        return m;
    }

    public static SimMouse Superstrike()
    {
        var m = new SimMouse { Name = "PRO X2 SUPERSTRIKE", DeviceType = 3, Battery = 70, Mode = 1 };
        m.AddName(); m.AddBattery();
        m.AddExtendedDpi(); m.AddReportRate(); m.AddAnalog(); m.AddOnboard(); m.AddFeatureSet();
        return m;
    }

    // ------------------------------------------------------------------ features

    private void AddName() => Add(FeatureId.DeviceName, (f, p) =>
    {
        var bytes = System.Text.Encoding.UTF8.GetBytes(Name);
        switch (f)
        {
            case 0: return B(bytes.Length);
            case 1: return bytes.Skip(p[0]).Take(16).ToArray();
            case 2: return B(DeviceType);
            default: return null;
        }
    });

    private void AddWireless() => Add(FeatureId.WirelessStatus, (f, p) => B(0));

    private void AddBattery() => Add(FeatureId.UnifiedBattery, (f, p) => f == 1 ? B(Battery, 4, Charging) : null);

    private void AddFirmware() => Add(FeatureId.FirmwareVersion, (f, p) =>
    {
        if (f == 0) return B(2);
        // entity 0: main application "MPM" 12.04 build 0009; entity 1: bootloader
        return p[0] == 0 ? B(0, 'M', 'P', 'M', 0x12, 0x04, 0x00, 0x09) : B(1, 'B', 'L', 'D', 0x01, 0x00, 0x00, 0x01);
    });

    private void AddControls() => Add(FeatureId.ReprogControls, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(Controls.Count);
            case 1:
            {
                var c = Controls[p[0]];
                return B(c.Cid >> 8, c.Cid & 0xFF, 0, 0, c.Flags, 0, 0, 0, c.Extra);
            }
            case 2:
            {
                var cid = p[0] << 8 | p[1];
                return B(p[0], p[1], Diverted.GetValueOrDefault(cid) ? 1 : 0);
            }
            case 3:
            {
                var cid = p[0] << 8 | p[1];
                Writes.Add((FeatureId.ReprogControls, 3, p.ToArray()));
                if ((p[2] & 0x02) != 0) Diverted[cid] = (p[2] & 0x01) != 0;
                return B(p[0], p[1], p[2]);
            }
            default: return null;
        }
    });

    private void AddDpi() => Add(FeatureId.AdjustableDpi, Recording(FeatureId.AdjustableDpi, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(1);
            case 1: return p[2] == 0 ? B(0, 0x00, 0xC8, 0xE0, 0x32, 0x1F, 0x40, 0, 0) : null;     // 200, then every 50 up to 8000, then the end marker
            case 2: return B(0, Dpi >> 8, Dpi & 0xFF, 0x03, 0xE8);
            case 3: Dpi = p[1] << 8 | p[2]; return B(0, p[1], p[2]);
            default: return null;
        }
    }, 3));

    private void AddSmartShift() => Add(FeatureId.SmartShift, Recording(FeatureId.SmartShift, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(SmartMode, SmartThreshold, 50);
            case 1: SmartMode = p[0] == 0 ? SmartMode : p[0]; SmartThreshold = p[1] == 0 ? SmartThreshold : p[1]; return B(p[0], p[1], p[2]);
            default: return null;
        }
    }, 1));

    private void AddHiRes() => Add(FeatureId.HiResWheel, Recording(FeatureId.HiResWheel, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(8, 0x07);                    // multiplier, flags
            case 1: return B(HiRes);
            case 2: HiRes = p[0]; return B(p[0]);
            default: return null;
        }
    }, 2));

    private void AddThumb() => Add(FeatureId.ThumbWheel, Recording(FeatureId.ThumbWheel, (f, p) =>
    {
        switch (f)
        {
            case 1: return B(ThumbReporting, ThumbInvert);
            case 2: ThumbReporting = p[0]; ThumbInvert = p[1]; return B(p[0], p[1]);
            default: return null;
        }
    }, 2));

    private void AddHaptics() => Add(FeatureId.Haptics, Recording(FeatureId.Haptics, (f, p) =>
    {
        switch (f)
        {
            case 1: return B(HapticEnabled, HapticLevel);
            case 2: HapticEnabled = p[0]; HapticLevel = p[1]; return B(p[0], p[1]);
            case 4: Played.Add(p[0]); return B(0);
            default: return null;
        }
    }, 2, 4));

    private void AddExtendedDpi() => Add(FeatureId.ExtendedDpi, Recording(FeatureId.ExtendedDpi, (f, p) =>
    {
        switch (f)
        {
            case 2:
                // sensor, two bytes, then the description: 100 to 32000 by 50 in two ranges, and the end marker
                return p[2] == 0 ? B(0, 0, 0, 0x00, 0x64, 0xE0, 0x32, 0x7D, 0x00, 0, 0) : null;
            case 5: return B(0, ExtDpi >> 8, ExtDpi & 0xFF, 0x03, 0x20, ExtDpi >> 8, ExtDpi & 0xFF, 0x03, 0x20, Lod);
            case 6: ExtDpi = p[1] << 8 | p[2]; Lod = p[5]; return B(0);
            default: return null;
        }
    }, 6));

    private void AddReportRate() => Add(FeatureId.ReportRate, Recording(FeatureId.ReportRate, (f, p) =>
    {
        switch (f)
        {
            case 1: return B(0, 0b1111111);              // 125 Hz to 8000 Hz
            case 2: return B(RateIndex);
            case 3: RateIndex = p[0]; return B(p[0]);
            default: return null;
        }
    }, 3));

    private void AddAnalog() => Add(FeatureId.AnalogButtons, Recording(FeatureId.AnalogButtons, (f, p) =>
    {
        switch (f)
        {
            case 0: return B(0, 3, 40 >> 0, 20, 20);     // flags, three buttons, maxima times 4: actuation 10, rapid 5, haptics 5
            case 2:
            {
                var i = p[0];
                return B(i, Actuation[i] << 2, Rapid[i] << 2 | 1, TriggerHaptics[i] << 2);
            }
            case 1:
            {
                var i = p[0];
                Actuation[i] = p[1] >> 2; Rapid[i] = p[2] >> 2; TriggerHaptics[i] = p[3] >> 2;
                return B(i);
            }
            default: return null;
        }
    }, 1));

    /// <summary>Onboard memory: sector 0 is the directory, sector 1 the profile the mouse runs (the real one read from a Superstrike).</summary>
    private void AddOnboard()
    {
        Memory[1] = Hex(RealSector1);
        var dir = new byte[255];
        Array.Fill(dir, (byte)0xFF);
        dir[0] = 0; dir[1] = 1; dir[2] = 1; dir[3] = 0;
        dir[4] = 0xFF; dir[5] = 0xFF;
        var crc = Crc16.Ccitt(dir.Take(253));
        dir[253] = (byte)(crc >> 8); dir[254] = (byte)(crc & 0xFF);
        Memory[0] = dir;
        Add(FeatureId.OnboardProfiles, Recording(FeatureId.OnboardProfiles, (f, p) =>
        {
            switch (f)
            {
                case 0: return B(0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF);
                case 1: Mode = p[0]; return B(p[0]);
                case 2: return B(Mode);
                case 3: CurrentSector = p[0] << 8 | p[1]; return B(p[0], p[1]);
                case 0xC: DpiStep = p[0]; return B(p[0]);
                case 5:
                {
                    var sector = p[0] << 8 | p[1]; var offset = p[2] << 8 | p[3];
                    if (!Memory.TryGetValue(sector, out var mem)) return null;
                    var chunk = new byte[16];
                    for (var i = 0; i < 16; i++) chunk[i] = offset + i < mem.Length ? mem[offset + i] : (byte)0;
                    return chunk;
                }
                case 6:
                {
                    // sector, offset, length: the write pointer is set explicitly
                    var off = p[2] << 8 | p[3];
                    writeSector = p[0] << 8 | p[1]; writeLength = p[4] << 8 | p[5];
                    if (off == 0 || writeBuffer.Length != writeLength) writeBuffer = new byte[writeLength];
                    writePos = off;
                    return B(0);
                }
                case 7:
                    ChunkWrites++;
                    foreach (var b in p.Take(Math.Min(16, writeLength - writePos))) writeBuffer[writePos++] = b;
                    return B(0);
                case 8:
                {
                    var data = writeBuffer.ToArray();
                    if (CorruptWrites > 0 && data.Length > 10) { data[10] ^= 0xFF; CorruptWrites--; }
                    Memory[writeSector] = data;
                    return B(0);
                }
                default: return null;
            }
        }, 1, 3, 6, 7, 8, 0xC));
    }

    public const string RealSector1 = "030300002003200302B004B0040240064006026009600902800C800C0200000000FF00FFFFFF14080C14080C3C002C018001000180010002800100048001000880010010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF0300000000001F400000000300000000001F400000000300000000001F403200000300000000001F40320000032A38";

    public static byte[] Hex(string hex) => Enumerable.Range(0, hex.Length / 2).Select(i => Convert.ToByte(hex.Substring(i * 2, 2), 16)).ToArray();

    /// <summary>The identify, status read and so on for a device, as the service would run them on arrival.</summary>
    public async Task<HidppDevice> Found(int pingTries = 3)
    {
        var dev = new HidppDevice(this);
        var outcome = await Discovery.Identify(dev, pingTries);
        if (outcome != DiscoverOutcome.Ready) throw new InvalidOperationException("not found: " + outcome);
        await StatusReader.Read(dev);
        return dev;
    }

    public int WriteCount(ushort feature) => Writes.Count(w => w.Feature == feature);
}
