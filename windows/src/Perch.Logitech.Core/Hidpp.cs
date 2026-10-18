using System.Collections.Concurrent;

namespace Perch.Logitech.Core;

/// <summary>
/// HID++ 2.0 in one paragraph: every request is a 20-byte "long" report
/// <c>[0x11, deviceIndex, featureIndex, function&lt;&lt;4 | softwareId, params...]</c>. Feature index 0 is IRoot, which maps a 16-bit
/// feature id (such as 0x1B04, button remapping) to the index that particular device uses for it. A receiver addresses its
/// devices by index 1 to 6; a Bluetooth device is the device itself, at index 0xFF.
/// </summary>
public static class Hidpp
{
    public const byte ShortId = 0x10, LongId = 0x11, VeryLongId = 0x12;
    public const int LongLength = 20, ShortLength = 7;
    public const byte BluetoothIndex = 0xFF;

    /// <summary>A long request. <paramref name="parameters"/> beyond the sixteen that fit are dropped.</summary>
    public static byte[] BuildLong(byte deviceIndex, byte featureIndex, int function, int softwareId, params byte[] parameters)
    {
        var r = new byte[LongLength];
        r[0] = LongId; r[1] = deviceIndex; r[2] = featureIndex;
        r[3] = (byte)(((function & 0x0F) << 4) | (softwareId & 0x0F));
        for (var i = 0; i < parameters.Length && 4 + i < LongLength; i++) r[4 + i] = parameters[i];
        return r;
    }

    /// <summary>Hex of a report for the log, for example "11 02 05 1A 00".</summary>
    public static string Hex(IEnumerable<byte> bytes) => string.Join(" ", bytes.Select(b => b.ToString("X2")));

    public static byte[] Bytes(params int[] values) => values.Select(v => (byte)v).ToArray();

    public static ushort Word(byte high, byte low) => (ushort)(high << 8 | low);

    /// <summary>Classify a report that arrived. <paramref name="fromReceiver"/> is true for a receiver's channel (not Bluetooth).</summary>
    public static ParsedReport Parse(byte[] r, bool fromReceiver)
    {
        if (r.Length < 5) return default;
        // HID++ 1.0 notification from a receiver: a device has connected or dropped.
        if (r[0] == ShortId && r[2] == 0x41 && fromReceiver)
            return new ParsedReport(ReportKind.ConnectionNotice, r[1], 0, 0, 0, 0, (r[4] & 0x40) != 0);
        // An error answer, HID++ 2.0 or 1.0: [id, index, 0xFF or 0x8F, request feature, request function|sw, code]
        if (r.Length > 5 && (((r[0] == LongId || r[0] == VeryLongId) && r[2] == 0xFF) || (r[0] == ShortId && r[2] == 0x8F)))
            return new ParsedReport(ReportKind.Error, r[1], r[3], (byte)(r[4] >> 4), (byte)(r[4] & 0x0F), r[5], false);
        if (r[0] != LongId && r[0] != VeryLongId) return default;
        var sw = (byte)(r[3] & 0x0F);
        return new ParsedReport(sw != 0 ? ReportKind.Reply : ReportKind.Notification, r[1], r[2], (byte)(r[3] >> 4), sw, 0, false);
    }

    /// <summary>The 16-bit value at <paramref name="at"/> and the next byte, high byte first. Zero when the report is too short.</summary>
    public static int Be16(byte[] r, int at) => at + 1 < r.Length ? r[at] << 8 | r[at + 1] : 0;

    public static int Signed16(byte[] r, int at) => (short)Be16(r, at);
}

public enum ReportKind { Unknown, Reply, Error, ConnectionNotice, Notification }

public readonly record struct ParsedReport(ReportKind Kind, byte Index, byte Feature, byte Function, byte SoftwareId, byte ErrorCode, bool LinkLost);

/// <summary>
/// Matches answers to the requests waiting for them. A request is identified by the device index, the feature index it was sent to
/// and the software id it carried, so several devices on one receiver can be asked at once. An error answer completes the waiting
/// request with null, which is how an empty receiver slot fails quickly instead of waiting out its timeout.
/// </summary>
public sealed class ResponseRouter
{
    private readonly ConcurrentDictionary<(byte Index, byte Feature, byte Sw), TaskCompletionSource<byte[]?>> pending = new();
    private int lastError;

    /// <summary>The error code of the most recent error answer (0 if none yet). For the log only.</summary>
    public int LastErrorCode => Volatile.Read(ref lastError);

    public int PendingCount => pending.Count;

    /// <summary>Register a request that is about to be sent. The task finishes with the answer, or null on an error answer or a timeout.</summary>
    public Task<byte[]?> Expect(byte index, byte feature, byte sw, int timeoutMs)
    {
        var key = (index, feature, sw);
        var tcs = new TaskCompletionSource<byte[]?>(TaskCreationOptions.RunContinuationsAsynchronously);
        pending[key] = tcs;
        return Wait(key, tcs, timeoutMs);
    }

    private async Task<byte[]?> Wait((byte, byte, byte) key, TaskCompletionSource<byte[]?> tcs, int timeoutMs)
    {
        using var cts = new CancellationTokenSource();
        var timer = Task.Delay(timeoutMs, cts.Token);
        var done = await Task.WhenAny(tcs.Task, timer).ConfigureAwait(false);
        if (done == tcs.Task) { cts.Cancel(); return await tcs.Task.ConfigureAwait(false); }
        // Timed out. Only remove our own entry: a newer request may have reused the key.
        if (pending.TryGetValue(key, out var current) && ReferenceEquals(current, tcs)) pending.TryRemove(key, out _);
        tcs.TrySetResult(null);
        return null;
    }

    /// <summary>The request could not be sent: stop waiting for it.</summary>
    public void Cancel(byte index, byte feature, byte sw)
    {
        if (pending.TryRemove((index, feature, sw), out var tcs)) tcs.TrySetResult(null);
    }

    /// <summary>Offer a report that arrived. True if it answered (or failed) a waiting request, so it is not a notification.</summary>
    public bool TryComplete(byte[] report, bool fromReceiver = true)
    {
        var p = Hidpp.Parse(report, fromReceiver);
        switch (p.Kind)
        {
            case ReportKind.Error:
                Volatile.Write(ref lastError, p.ErrorCode);
                if (pending.TryRemove((p.Index, p.Feature, p.SoftwareId), out var failed)) { failed.TrySetResult(null); return true; }
                return true;           // an error nobody waits for any more is still not a notification
            case ReportKind.Reply:
                if (pending.TryRemove((p.Index, p.Feature, p.SoftwareId), out var waiting)) { waiting.TrySetResult(report); return true; }
                return false;
            default:
                return false;
        }
    }
}
