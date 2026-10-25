namespace Perch.Keyboards.Core;

/// <summary>Which keys the person holds to unlock a Vial keyboard, as (row, column) of its matrix.</summary>
public readonly record struct VialKeyPosition(int Row, int Col)
{
    public override string ToString() => $"row {Row}, column {Col}";
}

/// <summary>A Vial keyboard's answer to <c>FE 00</c>: the protocol it speaks and the id that says which firmware build this is.</summary>
public sealed record VialIdentity(int Protocol, ulong KeyboardId)
{
    /// <summary>The id as the 16 hex digits Vial's tools show, most significant byte first.</summary>
    public string KeyboardIdHex => KeyboardId.ToString("x16", System.Globalization.CultureInfo.InvariantCulture);
}

/// <summary>The lock state of a Vial keyboard (<c>FE 05</c>): locked, unlocked, or an unlock under way, with the keys that unlock it.</summary>
public sealed record VialLockStatus(bool Unlocked, bool InProgress, IReadOnlyList<VialKeyPosition> UnlockKeys);

/// <summary>An unlock poll's answer (<c>FE 07</c>): the state, and the firmware's countdown while the keys are held.</summary>
public sealed record VialUnlockPoll(bool Unlocked, bool InProgress, int Counter);

/// <summary>How many of each dynamic entry the firmware has (<c>FE 0D 00</c>), and its feature bits.</summary>
public sealed record VialDynamicCounts(int TapDance, int Combos, int KeyOverrides, int AltRepeat, int FeatureBits);

/// <summary>A QMK setting read (<c>FE 0A</c>): the status the firmware gave and, if it was 0 (ok), the value.</summary>
public sealed record VialSettingValue(int Status, long Value)
{
    public bool Ok => Status == 0;
}

/// <summary>
/// Vial's wire protocol on top of VIA's raw HID channel: every Vial command is a 32-byte packet that starts <c>0xFE</c> and a sub-command.
/// This file only builds request packets and reads replies; nothing here talks to a keyboard. Written from the Vial and QMK public protocol
/// descriptions and checked against a real Ergohaven Velvet (see <c>docs/vial.md</c> and <c>docs/fixtures/vial</c>).
/// <para>
/// Vial's replies do <b>not</b> repeat the request's command bytes the way VIA's do (the reply to <c>FE 00</c> starts with the protocol number),
/// so <see cref="Via.IsReply"/> takes any reply to a <c>0xFE</c> request. The transport throws away anything stale before each request.
/// </para>
/// </summary>
public static class Vial
{
    public const byte Prefix = 0xFE;
    /// <summary>Bytes of the compressed definition in each <c>FE 02</c> reply.</summary>
    public const int BlockSize = 32;
    /// <summary>A keyboard's compressed definition is a few kilobytes; one claiming more than this is not believed.</summary>
    public const int MaxDefinitionBytes = 512 * 1024;
    /// <summary>Vial protocol numbers are small (6 at the time of writing); anything above this is not a Vial reply.</summary>
    public const int MaxPlausibleProtocol = 100;
    /// <summary>The firmware's own limit on the unlock hold, as Vial documents it (a countdown from 50 in steps of the poll).</summary>
    public const int DefaultUnlockCounter = 50;

    public static class Sub
    {
        public const byte KeyboardId = 0x00;
        public const byte DefinitionSize = 0x01;
        public const byte DefinitionBlock = 0x02;
        public const byte UnlockStatus = 0x05;
        /// <summary>WRITE: begins an unlock.</summary>
        public const byte UnlockStart = 0x06;
        public const byte UnlockPoll = 0x07;
        /// <summary>WRITE: locks the keyboard.</summary>
        public const byte Lock = 0x08;
        public const byte SettingsGet = 0x0A;
        /// <summary>WRITE: sets a QMK setting.</summary>
        public const byte SettingsSet = 0x0B;
        public const byte DynamicEntry = 0x0D;
    }

    // ---- requests (reads)

    public static byte[] RequestKeyboardId() => Via.Pad(Prefix, Sub.KeyboardId);
    public static byte[] RequestDefinitionSize() => Via.Pad(Prefix, Sub.DefinitionSize);

    public static byte[] RequestDefinitionBlock(uint block) =>
        Via.Pad(Prefix, Sub.DefinitionBlock, (byte)block, (byte)(block >> 8), (byte)(block >> 16), (byte)(block >> 24));

    public static byte[] RequestUnlockStatus() => Via.Pad(Prefix, Sub.UnlockStatus);
    public static byte[] RequestUnlockPoll() => Via.Pad(Prefix, Sub.UnlockPoll);
    public static byte[] RequestDynamicCounts() => Via.Pad(Prefix, Sub.DynamicEntry, 0x00);
    public static byte[] RequestSetting(ushort qsid) => Via.Pad(Prefix, Sub.SettingsGet, (byte)qsid, (byte)(qsid >> 8));

    // ---- requests that change the keyboard. Only ever sent because the person asked (Unlock, Lock, changing a setting).

    /// <summary>WRITE. Starts an unlock: the person then holds the unlock keys on the keyboard.</summary>
    public static byte[] RequestUnlockStart() => Via.Pad(Prefix, Sub.UnlockStart);

    /// <summary>WRITE. Locks the keyboard.</summary>
    public static byte[] RequestLock() => Via.Pad(Prefix, Sub.Lock);

    /// <summary>WRITE. Sets a QMK setting: the id (u16) and the value, little-endian, <paramref name="width"/> bytes (1, 2 or 4).</summary>
    public static byte[] RequestSetSetting(ushort qsid, long value, int width)
    {
        if (width is not (1 or 2 or 4)) throw new ArgumentOutOfRangeException(nameof(width));
        var bytes = new List<byte> { Prefix, Sub.SettingsSet, (byte)qsid, (byte)(qsid >> 8) };
        for (var i = 0; i < width; i++) bytes.Add((byte)(value >> (8 * i)));
        return Via.Pad(bytes.ToArray());
    }

    // ---- replies

    /// <summary>
    /// The protocol and keyboard id from an <c>FE 00</c> reply. Null if it does not look like one, which is how a plain VIA keyboard answers
    /// (it repeats the packet with 0xFF first, or with the command byte unchanged), so the board stays a VIA board.
    /// </summary>
    public static VialIdentity? ParseKeyboardId(byte[]? reply)
    {
        if (reply == null || reply.Length < 12) return null;
        var protocol = (long)U32(reply, 0);
        if (protocol < 1 || protocol > MaxPlausibleProtocol) return null;
        var id = (ulong)U32(reply, 4) | (ulong)U32(reply, 8) << 32;
        return id == 0 ? null : new VialIdentity((int)protocol, id);
    }

    /// <summary>The compressed definition's size from an <c>FE 01</c> reply, or null if it is missing or not believable.</summary>
    public static int? ParseDefinitionSize(byte[]? reply)
    {
        if (reply == null || reply.Length < 4) return null;
        var size = U32(reply, 0);
        return size >= 1 && size <= MaxDefinitionBytes ? (int)size : null;
    }

    public static int BlockCount(int size) => (size + BlockSize - 1) / BlockSize;

    /// <summary>Put the blocks of a definition together and keep <paramref name="size"/> bytes. Null if there are too few bytes.</summary>
    public static byte[]? AssembleDefinition(int size, IReadOnlyList<byte[]> blocks)
    {
        var data = new byte[blocks.Count * BlockSize];
        for (var i = 0; i < blocks.Count; i++)
        {
            if (blocks[i].Length < BlockSize) return null;
            Array.Copy(blocks[i], 0, data, i * BlockSize, BlockSize);
        }
        return data.Length < size ? null : data.AsSpan(0, size).ToArray();
    }

    /// <summary>The lock state from an <c>FE 05</c> reply: unlocked, unlock in progress, then (row, column) pairs until 0xFF.</summary>
    public static VialLockStatus? ParseLockStatus(byte[]? reply)
    {
        if (reply == null || reply.Length < 2 || reply[0] > 1 || reply[1] > 1) return null;
        var keys = new List<VialKeyPosition>();
        for (var i = 2; i + 1 < reply.Length; i += 2)
        {
            if (reply[i] == 0xFF) break;
            keys.Add(new VialKeyPosition(reply[i], reply[i + 1]));
        }
        return new VialLockStatus(reply[0] == 1, reply[1] == 1, keys);
    }

    /// <summary>An <c>FE 07</c> reply: unlocked, in progress, and the firmware's countdown of the hold (it falls while the keys are held and resets when they are let go).</summary>
    public static VialUnlockPoll? ParseUnlockPoll(byte[]? reply)
    {
        if (reply == null || reply.Length < 3 || reply[0] > 1 || reply[1] > 1) return null;
        return new VialUnlockPoll(reply[0] == 1, reply[1] == 1, reply[2]);
    }

    public static VialDynamicCounts? ParseDynamicCounts(byte[]? reply) =>
        reply == null || reply.Length < 5 ? null : new VialDynamicCounts(reply[0], reply[1], reply[2], reply[3], reply[4]);

    /// <summary>A QMK setting from an <c>FE 0A</c> reply: byte 0 is the status (0 is ok), the value follows little-endian, <paramref name="width"/> bytes.</summary>
    public static VialSettingValue? ParseSetting(byte[]? reply, int width)
    {
        if (reply == null || width is not (1 or 2 or 4) || reply.Length < 1 + width) return null;
        long value = 0;
        for (var i = 0; i < width; i++) value |= (long)reply[1 + i] << (8 * i);
        return new VialSettingValue(reply[0], value);
    }

    private static uint U32(byte[] b, int at) => (uint)(b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24);

    // ---- writes while locked

    /// <summary>
    /// Why a keyboard may not be written to right now: it is a Vial keyboard and it is locked. Null when writing is fine, which includes every plain
    /// VIA keyboard (they have no lock) and a Vial keyboard that has been unlocked.
    /// </summary>
    public static string? WriteRefusal(bool isVial, bool unlocked) =>
        isVial && !unlocked ? LockedMessage : null;

    public const string LockedMessage = "Unlock the keyboard first: press Unlock on this page, then hold the keys it shows.";

    /// <summary>
    /// The first Vial protocol that reads a macro's 16-bit key form. Vial's macros are the same bytes Perch writes for VIA (a typed character is its own byte, an action
    /// starts with 1, keys above 0xFF are 16-bit, a delay is two bytes, each macro ends in a zero), checked against Vial's own macro reader. Before this protocol only
    /// 8-bit keycodes are read, which Perch's macros do not stay within. The Mac app uses the same rule (<c>KeyboardService.macroEditingBlock</c>).
    /// </summary>
    public const int MacroSixteenBitProtocol = 4;

    /// <summary>Why macros cannot be saved on a Vial keyboard of this protocol, or null if they can (protocol 4 and later). Reading is always allowed.</summary>
    public static string? MacroEditingBlock(int vialProtocol) =>
        vialProtocol >= MacroSixteenBitProtocol ? null
            : $"This keyboard speaks Vial protocol {vialProtocol}, whose macros cannot hold every key Perch can put in one, so Perch shows its macros but does not change them.";
}

public enum VialUnlockPhase { Idle, Started, Polling, Unlocked, Failed }

/// <summary>
/// The unlock sequence as a pure state machine, so the sequencing is tested without a keyboard. The app: reads the unlock keys (<c>FE 05</c>),
/// calls <see cref="Begin"/>, sends <c>FE 06</c> and calls <see cref="StartSent"/>, then polls <c>FE 07</c> every <see cref="PollInterval"/>
/// and feeds each answer to <see cref="OnPoll"/> (or <see cref="OnNoAnswer"/>) with the time since the unlock began.
/// It ends Unlocked when the keyboard says so, or Failed after <see cref="Timeout"/> or when the keyboard stops waiting or stops answering.
/// </summary>
public sealed class VialUnlockMachine
{
    public static readonly TimeSpan PollInterval = TimeSpan.FromMilliseconds(200);
    public static readonly TimeSpan Timeout = TimeSpan.FromSeconds(60);
    public const int MaxMissedPolls = 5;

    public VialUnlockPhase Phase { get; private set; } = VialUnlockPhase.Idle;
    public IReadOnlyList<VialKeyPosition> Keys { get; private set; } = Array.Empty<VialKeyPosition>();
    /// <summary>0 to 1: how far the hold has got.</summary>
    public double Progress { get; private set; }
    public string? FailureReason { get; private set; }

    private int highestCounter;
    private int missed;

    public bool IsActive => Phase is VialUnlockPhase.Started or VialUnlockPhase.Polling;

    /// <summary>Idle or finished to Started, with the keys the person must hold. Ignored while an unlock is already under way.</summary>
    public bool Begin(IReadOnlyList<VialKeyPosition> keys)
    {
        if (IsActive) return false;
        Phase = VialUnlockPhase.Started;
        Keys = keys;
        Progress = 0;
        FailureReason = null;
        highestCounter = 0;
        missed = 0;
        return true;
    }

    /// <summary>The start command was sent: now poll.</summary>
    public void StartSent()
    {
        if (Phase == VialUnlockPhase.Started) Phase = VialUnlockPhase.Polling;
    }

    /// <summary>The start command could not be sent or was not answered.</summary>
    public void StartFailed(string reason) => Fail(reason);

    public void OnPoll(VialUnlockPoll poll, TimeSpan elapsed)
    {
        if (Phase != VialUnlockPhase.Polling) return;
        missed = 0;
        if (poll.Unlocked) { Phase = VialUnlockPhase.Unlocked; Progress = 1; return; }
        if (!poll.InProgress) { Fail("The keyboard stopped waiting for the keys. Press Unlock to try again."); return; }
        // The firmware counts down while the keys are held; the first value seen is taken as the full hold.
        if (poll.Counter > highestCounter) highestCounter = poll.Counter;
        Progress = highestCounter > 0 ? Math.Clamp(1.0 - (double)poll.Counter / highestCounter, 0, 0.99) : 0;
        if (elapsed >= Timeout) Fail("The keys were not held long enough. Press Unlock to try again.");
    }

    public void OnNoAnswer(TimeSpan elapsed)
    {
        if (Phase != VialUnlockPhase.Polling) return;
        missed++;
        if (missed >= MaxMissedPolls) Fail("The keyboard stopped answering.");
        else if (elapsed >= Timeout) Fail("The keys were not held long enough. Press Unlock to try again.");
    }

    public void Cancel()
    {
        if (IsActive) { Phase = VialUnlockPhase.Idle; Progress = 0; }
    }

    /// <summary>A lock state read outside an unlock (on connect, every few seconds): the keyboard's word wins unless an unlock is under way.</summary>
    public void OnLockStatus(bool unlocked)
    {
        if (IsActive) return;
        Phase = unlocked ? VialUnlockPhase.Unlocked : VialUnlockPhase.Idle;
        Progress = unlocked ? 1 : 0;
        FailureReason = null;
    }

    private void Fail(string reason)
    {
        Phase = VialUnlockPhase.Failed;
        FailureReason = reason;
    }
}
