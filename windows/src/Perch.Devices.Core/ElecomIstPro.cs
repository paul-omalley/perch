namespace Perch.Devices.Core;

/// <summary>
/// How ELECOM Mouse Assistant sets the IST Pro's three resolution stages, as captured from the app itself (the Mac repo's
/// docs/captures/IST-PRO-PROTOCOL.md). The messages are plain 64-byte HID feature reports with report id 5; nothing here is encrypted.
///
///     set a stage   05 00 62 01 (5|6|7) 00 (cpi / 100) 00 ...        (stage 1, 2, 3)
///     commit        05 00 62 40 01 00 00 00 ...
///
/// Through the Bridge G1000 dongle the same message carries a routing byte, 04, after the report id. The mouse answers each
/// with the same message with 0x20 added to the command (01 becomes 21). A port of the Mac's ElecomProtocol.swift.
/// </summary>
public static class ElecomIstPro
{
    public const ushort VendorId = 0x056E;
    /// <summary>The wired mouse.</summary>
    public const ushort WiredPid = 0x018A;
    /// <summary>The Bridge G1000 dongle the wireless mouse talks through.</summary>
    public const ushort DonglePid = 0x01A9;

    public const byte ReportId = 5;
    public const int ReportLength = 64;
    public const int StageCount = 3;
    /// <summary>Resolution per stage, in CPI: from Mouse Assistant's own data (1 to 120, in hundreds).</summary>
    public const int CpiMin = 100, CpiMax = 12000, CpiStep = 100;
    /// <summary>What the three stages are on a mouse nobody has changed (Mouse Assistant's defaults).</summary>
    public static readonly IReadOnlyList<int> DefaultStages = new[] { 500, 1000, 1500 };

    /// <summary>The values a stage can take, lowest first.</summary>
    public static IReadOnlyList<int> CpiChoices { get; } = Enumerable.Range(CpiMin / CpiStep, (CpiMax - CpiMin) / CpiStep + 1).Select(i => i * CpiStep).ToArray();

    public static bool IsIstProPid(ushort pid) => pid is WiredPid or DonglePid;

    /// <summary>A value the mouse will accept: in range, in hundreds.</summary>
    public static int Clamped(int cpi)
    {
        var stepped = (int)(((long)cpi + CpiStep / 2) / CpiStep * CpiStep);
        return Math.Min(Math.Max(stepped, CpiMin), CpiMax);
    }

    /// <summary>Three valid stages from whatever was saved: missing or extra entries are filled from the defaults or dropped.</summary>
    public static int[] NormaliseStages(IReadOnlyList<int>? saved)
    {
        var result = new int[StageCount];
        for (var i = 0; i < StageCount; i++) result[i] = Clamped(saved != null && i < saved.Count ? saved[i] : DefaultStages[i]);
        return result;
    }

    /// <summary><paramref name="bridged"/> is for the dongle; direct is for the wired mouse.</summary>
    public static byte[] SetStageFrame(int stage, int cpi, bool bridged) =>
        Frame(bridged, 0x01, (byte)(5 + Math.Min(Math.Max(stage, 0), StageCount - 1)), (byte)(Clamped(cpi) / CpiStep));

    public static byte[] CommitFrame(bool bridged) => Frame(bridged, 0x40, 0x01, 0);

    /// <summary>The whole sequence for a set of stages: every stage, then the commit.</summary>
    public static IReadOnlyList<byte[]> Sequence(IReadOnlyList<int> stages, bool bridged)
    {
        var s = NormaliseStages(stages);
        var list = new List<byte[]>();
        for (var i = 0; i < StageCount; i++) list.Add(SetStageFrame(i, s[i], bridged));
        list.Add(CommitFrame(bridged));
        return list;
    }

    /// <summary>
    /// Does <paramref name="reply"/> answer <paramref name="request"/>? The mouse answers every message with command 0x21 and the same
    /// id; for a stage it also repeats the value. (Seen in the capture: a commit is answered 05 00 62 21 01 00 0a 00, and a stage
    /// 05 00 62 21 06 00 0b 00. The dongle first answers 05 80 ... while it is still working: that is not an answer.)
    /// </summary>
    public static bool Answers(byte[]? reply, byte[] request, bool bridged)
    {
        if (reply == null) return false;
        var b = bridged ? 2 : 1;                                    // the 00 byte that comes before 0x62
        if (reply.Length <= b + 5 || request.Length <= b + 5 || reply[0] != ReportId || request[0] != ReportId) return false;
        if (bridged && reply[1] != 0x04) return false;
        if (reply[b + 1] != 0x62 || reply[b + 2] != 0x21 || reply[b + 3] != request[b + 3]) return false;
        return request[b + 2] != 0x01 || reply[b + 5] == request[b + 5];
    }

    private static byte[] Frame(bool bridged, byte command, byte id, byte value)
    {
        var f = new byte[ReportLength];
        f[0] = ReportId;
        var i = 1;
        if (bridged) { f[i] = 0x04; i++; }
        f[i] = 0x00;
        f[i + 1] = 0x62;
        f[i + 2] = command;
        f[i + 3] = id;
        f[i + 4] = 0x00;
        f[i + 5] = value;
        f[i + 6] = 0x00;
        return f;
    }
}
