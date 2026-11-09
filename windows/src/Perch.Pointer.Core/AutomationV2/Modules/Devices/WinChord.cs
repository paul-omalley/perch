using System.Text.Json.Nodes;
using Perch.Core.Actions;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Shortcut text for the API (<c>ctrl+alt+t</c>) and the Windows way a shortcut action stores it (<c>target</c>: the chord text). The same words work on the Mac (see MacChord.swift): <c>cmd</c> and
/// <c>command</c> act as Ctrl here (as a shortcut recorded on a Mac does), <c>opt</c> and <c>option</c> are Alt. Pure.
/// </summary>
public static class WinChord
{
    private static readonly Dictionary<string, string> Words = new(StringComparer.OrdinalIgnoreCase)
    {
        ["cmd"] = "ctrl", ["command"] = "ctrl", ["control"] = "ctrl", ["opt"] = "alt", ["option"] = "alt", ["windows"] = "win", ["meta"] = "win", ["super"] = "win",
    };

    /// <summary>The chord in the order Ctrl, Alt, Shift, Win, key, or null when a word is unknown or there is not exactly one key.</summary>
    public static string? Normalise(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var parts = text.Split('+', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).ToList();
        if (text.TrimEnd().EndsWith("++", StringComparison.Ordinal)) parts.Add("plus");
        if (parts.Count == 0) return null;
        var mapped = string.Join("+", parts.Select(p => Words.TryGetValue(p, out var w) ? w : p));
        var keys = VirtualKeys.ParseChord(mapped);
        if (keys == null) return null;
        bool ctrl = false, alt = false, shift = false, win = false; ushort? key = null;
        foreach (var vk in keys)
        {
            switch (VirtualKeys.NameFor(vk))
            {
                case "ctrl": ctrl = true; break;
                case "alt": alt = true; break;
                case "shift": shift = true; break;
                case "win": win = true; break;
                default: if (key != null) return null; key = vk; break;
            }
        }
        if (key == null || VirtualKeys.NameFor(key.Value) is not { } name) return null;
        var o = new List<string>();
        if (ctrl) o.Add("ctrl"); if (alt) o.Add("alt"); if (shift) o.Add("shift"); if (win) o.Add("win");
        o.Add(name);
        return string.Join("+", o);
    }

    /// <summary>The members a shortcut action stores for this text: <c>{"target": "ctrl+alt+t"}</c>.</summary>
    public static JsonObject? Stored(string text) => Normalise(text) is { } chord ? new JsonObject { ["target"] = chord } : null;

    /// <summary>The text for a stored shortcut action: its own chord, else a Mac shortcut turned into the Windows chord, else null.</summary>
    public static string? Describe(JsonNode action)
    {
        if (Jx.Str(action["target"]) is { } t && Normalise(t) is { } chord) return chord;
        var keyCode = Nx.Int(action["keyCode"]);
        var mods = (action["modifiers"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!).ToList();
        return MacShortcuts.ToChordText(keyCode, mods);
    }
}

/// <summary>What a device's subtitle line says (<c>"Bluetooth · 82% battery · firmware RBM21"</c>): how it connects, its battery and its firmware, where it says them. Pure.</summary>
public static class DeviceSubtitle
{
    public sealed record Facts(string? Transport, int? Battery, bool? Charging, string? Firmware);

    public static Facts Parse(string? subtitle)
    {
        string? transport = null, firmware = null; int? battery = null; bool? charging = null;
        foreach (var raw in (subtitle ?? "").Split('·', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
        {
            var m = System.Text.RegularExpressions.Regex.Match(raw, @"^(\d{1,3})%\s*(battery|charging)?$", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
            if (m.Success) { battery = int.Parse(m.Groups[1].Value); charging = m.Groups[2].Value.Equals("charging", StringComparison.OrdinalIgnoreCase); continue; }
            if (raw.StartsWith("firmware ", StringComparison.OrdinalIgnoreCase)) { firmware = raw[9..].Trim(); continue; }
            if (transport == null) transport = Transport(raw);
        }
        return new Facts(transport, battery, charging, firmware);
    }

    private static string? Transport(string text)
    {
        var t = text.ToLowerInvariant();
        if (t.Contains("bluetooth")) return "bluetooth";
        if (t.Contains("receiver") || t.Contains("bolt") || t.Contains("unifying") || t.Contains("lightspeed") || t.Contains("dongle")) return "receiver";
        if (t.Contains("usb") || t.Contains("cable")) return "usb";
        return null;
    }
}
