using System.Collections.Concurrent;
using Perch.Keyboards.Core;
using Perch.Platform.Hid;

namespace Perch.Keyboards;

/// <summary>
/// VIA's 32-byte packets over the keyboard's vendor channel (usage page 0xFF60), as Windows presents it: a report id of 0, then the packet. Reports are collected
/// here (not by <see cref="HidDevice.Request"/>) so that anything that arrives while no request is waiting, such as a late reply to one that timed out, is thrown away
/// before the next request is sent, and so that a reply is only accepted if it repeats what that request was about (see <see cref="Via.IsReply"/>).
/// </summary>
internal sealed class HidViaTransport : IViaTransport, IDisposable
{
    private readonly HidDevice device;
    private readonly ConcurrentQueue<byte[]> inbox = new();
    private readonly SemaphoreSlim arrived = new(0);
    private const int InboxLimit = 64;

    public HidViaTransport(HidDevice device)
    {
        this.device = device;
        device.ReportReceived += OnReport;
    }

    private void OnReport(byte[] report)
    {
        if (ViaFraming.FromInputReport(report) is not { } packet) return;
        inbox.Enqueue(packet);
        while (inbox.Count > InboxLimit) inbox.TryDequeue(out _);       // another program talking on the channel must not fill memory
        arrived.Release();
    }

    public void DiscardPending()
    {
        while (inbox.TryDequeue(out _)) { }
        while (arrived.Wait(0)) { }
    }

    public byte[]? Transact(byte[] packet, int timeoutMs)
    {
        if (!device.IsOpen) return null;
        var report = ViaFraming.ToOutputReport(packet, device.Info.OutputLength);
        if (report == null) return null;
        DiscardPending();
        if (!device.Write(report)) return null;
        var deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
        while (true)
        {
            var left = deadline - DateTime.UtcNow;
            if (left <= TimeSpan.Zero || !arrived.Wait(left)) return null;
            while (inbox.TryDequeue(out var reply))
                if (Via.IsReply(reply, packet)) return reply;
        }
    }

    public void Dispose() => device.ReportReceived -= OnReport;
}
