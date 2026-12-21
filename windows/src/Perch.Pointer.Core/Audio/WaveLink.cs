using System.Text.Json;

namespace Perch.Pointer.Core.Audio;

/// <summary>One input of one Wave Link device that reports a mute.</summary>
public sealed record WaveLinkInput(string DeviceId, string InputId, bool IsWaveDevice, bool IsMuted);

/// <summary>Wave Link as the audio layer sees it. Main/UI thread only.</summary>
public interface IWaveLinkService
{
    bool IsReachable { get; }
    IReadOnlyList<WaveLinkInput> Inputs { get; }
    bool SetMuted(bool muted, string deviceId, string inputId);
    bool WantsConnection { get; set; }
    Action? OnChange { get; set; }
}

public static class WaveLinkWire
{
    public const int FirstPort = 1884;
    public const int PortCount = 10;
    public const string OriginHeader = "streamdeck://";

    public abstract record WireMessage
    {
        public sealed record Response(int Id, bool Ok) : WireMessage;
        public sealed record Notification(string Method) : WireMessage;
        public sealed record Other : WireMessage;
    }

    public static string ApplicationInfoRequest(int id) =>
        JsonSerializer.Serialize(new { id, jsonrpc = "2.0", method = "getApplicationInfo" });

    public static string InputDevicesRequest(int id) =>
        JsonSerializer.Serialize(new { id, jsonrpc = "2.0", method = "getInputDevices" });

    public static string SetMutedRequest(int id, string deviceId, string inputId, bool muted) =>
        JsonSerializer.Serialize(new
        {
            id,
            jsonrpc = "2.0",
            method = "setInputDevice",
            @params = new { id = deviceId, inputs = new[] { new { id = inputId, isMuted = muted } } },
        });

    public static bool IsWaveLinkApplicationInfo(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.ValueKind == JsonValueKind.Object
                && doc.RootElement.TryGetProperty("result", out var result)
                && result.ValueKind == JsonValueKind.Object
                && result.TryGetProperty("appID", out var appId)
                && appId.ValueKind == JsonValueKind.String
                && appId.GetString() == "EWL";
        }
        catch (JsonException) { return false; }
    }

    public static IReadOnlyList<WaveLinkInput> ParseInputs(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return Array.Empty<WaveLinkInput>();
            var target = root.TryGetProperty("result", out var result) && result.ValueKind == JsonValueKind.Object ? result : root;
            if (!target.TryGetProperty("inputDevices", out var devices) || devices.ValueKind != JsonValueKind.Array)
                return Array.Empty<WaveLinkInput>();

            var inputs = new List<WaveLinkInput>();
            foreach (var device in devices.EnumerateArray())
            {
                if (device.ValueKind != JsonValueKind.Object) continue;
                if (!device.TryGetProperty("id", out var devIdEl) || devIdEl.ValueKind != JsonValueKind.String) continue;
                var deviceId = devIdEl.GetString()!;
                var isWave = device.TryGetProperty("isWaveDevice", out var waveEl) && waveEl.ValueKind == JsonValueKind.True;
                if (!device.TryGetProperty("inputs", out var list) || list.ValueKind != JsonValueKind.Array) continue;
                foreach (var input in list.EnumerateArray())
                {
                    if (input.ValueKind != JsonValueKind.Object) continue;
                    if (!input.TryGetProperty("id", out var inIdEl) || inIdEl.ValueKind != JsonValueKind.String) continue;
                    if (!input.TryGetProperty("isMuted", out var mutedEl) || mutedEl.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) continue;
                    inputs.Add(new WaveLinkInput(deviceId, inIdEl.GetString()!, isWave, mutedEl.GetBoolean()));
                }
            }
            return inputs;
        }
        catch (JsonException) { return Array.Empty<WaveLinkInput>(); }
    }

    public static IReadOnlyList<WaveLinkInput> ApplyChange(string json, IReadOnlyList<WaveLinkInput> inputs)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return inputs;
            var target = root.TryGetProperty("params", out var p) && p.ValueKind == JsonValueKind.Object ? p : root;
            if (!target.TryGetProperty("id", out var devIdEl) || devIdEl.ValueKind != JsonValueKind.String) return inputs;
            if (!target.TryGetProperty("inputs", out var list) || list.ValueKind != JsonValueKind.Array) return inputs;

            var deviceId = devIdEl.GetString()!;
            var next = inputs.ToList();
            var changed = false;
            foreach (var input in list.EnumerateArray())
            {
                if (input.ValueKind != JsonValueKind.Object) continue;
                if (!input.TryGetProperty("id", out var inIdEl) || inIdEl.ValueKind != JsonValueKind.String) continue;
                if (!input.TryGetProperty("isMuted", out var mutedEl) || mutedEl.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) continue;
                var inputId = inIdEl.GetString()!;
                var muted = mutedEl.GetBoolean();
                var idx = next.FindIndex(x => x.DeviceId == deviceId && x.InputId == inputId);
                if (idx >= 0 && next[idx].IsMuted != muted)
                {
                    next[idx] = next[idx] with { IsMuted = muted };
                    changed = true;
                }
            }
            return changed ? next : inputs;
        }
        catch (JsonException) { return inputs; }
    }

    public static WireMessage ParseMessage(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return new WireMessage.Other();
            if (root.TryGetProperty("id", out var idEl) && idEl.ValueKind == JsonValueKind.Number && idEl.TryGetInt32(out var id))
                return new WireMessage.Response(id, !root.TryGetProperty("error", out _));
            if (root.TryGetProperty("method", out var methodEl) && methodEl.ValueKind == JsonValueKind.String)
                return new WireMessage.Notification(methodEl.GetString()!);
            return new WireMessage.Other();
        }
        catch (JsonException) { return new WireMessage.Other(); }
    }

    public static bool NeedsRefetch(string method) =>
        method != "inputDeviceChanged" && method.StartsWith("inputDevice", StringComparison.Ordinal);
}

public static class WaveLinkMatch
{
    public const string ElgatoVendorId = "VID_0FD9";

    /// <summary>Matches a Wave Link input against a macOS CoreAudio UID or a Windows USB serial string.</summary>
    public static WaveLinkInput? InputForUid(string uid, IReadOnlyList<WaveLinkInput> inputs, string? usbSerial = null)
    {
        var uidParts = uid.Split(':', StringSplitOptions.RemoveEmptyEntries).ToHashSet(StringComparer.Ordinal);
        foreach (var input in inputs)
        {
            if (!input.IsWaveDevice) continue;
            var space = input.DeviceId.LastIndexOf(' ');
            var serial = space >= 0 ? input.DeviceId[(space + 1)..] : input.DeviceId;
            if (string.IsNullOrEmpty(serial)) continue;
            if (uidParts.Contains(serial)) return input;
            if (!string.IsNullOrEmpty(usbSerial) && string.Equals(usbSerial, serial, StringComparison.OrdinalIgnoreCase))
                return input;
        }
        return null;
    }

    /// <summary>Extracts the USB serial segment from a Windows PnP device instance ID (e.g. USB\VID_0FD9&amp;PID_007D\A1B2C3D4).</summary>
    public static string? ExtractElgatoSerial(string deviceInstanceId)
    {
        if (string.IsNullOrWhiteSpace(deviceInstanceId)) return null;
        if (deviceInstanceId.IndexOf(ElgatoVendorId, StringComparison.OrdinalIgnoreCase) < 0) return null;
        var parts = deviceInstanceId.Split('\\', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 3) return null;
        var serial = parts[^1];
        // Composite child / hub-generated IDs contain '&' and are not hardware USB serial numbers.
        return serial.Contains('&') ? null : serial;
    }

    /// <summary>True for Wave Link's virtual mixer endpoints (excluded from hardware Wave device routing).</summary>
    public static bool IsVirtualWaveLinkEndpoint(string name) =>
        !string.IsNullOrEmpty(name) && name.Contains("Wave Link", StringComparison.OrdinalIgnoreCase);

    /// <summary>True when a device is a physical Elgato Wave device (either macOS CoreAudio UID or Windows USB serial + Wave name).</summary>
    public static bool LooksLikeWaveDevice(string uid, string name, string? usbSerial = null)
    {
        if (IsVirtualWaveLinkEndpoint(name)) return false;
        if (uid.StartsWith("AppleUSBAudioEngine:Elgato:", StringComparison.Ordinal) && name.Contains("Wave", StringComparison.Ordinal))
            return true;
        if (!string.IsNullOrEmpty(usbSerial) && name.Contains("Wave", StringComparison.OrdinalIgnoreCase))
            return true;
        return false;
    }
}
