using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// Whether a saved config file can be trusted, for <c>perch doctor</c> (contract section 11.1, check <c>config.valid</c>). Pure: it takes the file's text.
/// The Mac app runs the same checks with the same wording (<c>ConfigHealth.swift</c>): the file reads, its version is one this Perch knows, and no value is outside the range
/// the settings accept (a hand-edited file can hold one; Perch holds it inside the range when it uses it).
/// </summary>
public static class ConfigHealth
{
    /// <summary>The newest config version this Perch reads.</summary>
    public const int CurrentVersion = 2;

    /// <summary>What is wrong with the file, in plain words; empty when it is fine. Null text means there is no file yet, which is fine: Perch writes one on first run.</summary>
    public static List<string> Problems(string? text)
    {
        var out_ = new List<string>();
        if (text == null) return out_;
        if (string.IsNullOrWhiteSpace(text)) { out_.Add("The config file is empty."); return out_; }
        AppConfig config;
        try { config = ConfigStore.Decode(text); }
        catch (Exception e) when (e is JsonException or InvalidDataException or NotSupportedException) { out_.Add($"The config file could not be read: {Reason(e)}."); return out_; }
        if (config.Version > CurrentVersion) out_.Add($"The config file is from a newer Perch (version {config.Version}; this one reads up to {CurrentVersion}).");
        else if (config.Version < 1) out_.Add($"The config file has an unknown version ({config.Version}).");
        void Check<T>(string name, T value, T clamped) where T : class
        {
            if (ConfigJson.Serialize(value) != ConfigJson.Serialize(clamped)) out_.Add($"The \"{name}\" settings have a value out of range. Perch holds it inside the limit when it uses it.");
        }
        var ring = PointerConfig.Ring(config); Check("ring", ring, ring.Clamped());
        var keystrokes = PointerConfig.Keystrokes(config); Check("keystrokes", keystrokes, keystrokes.Clamped());
        var keepAwake = PointerConfig.KeepAwake(config); Check("keepAwake", keepAwake, keepAwake.Clamped());
        var desktop = PointerConfig.Desktop(config); Check("desktop", desktop, desktop.Clamped());
        var mirror = PointerConfig.Mirror(config); Check("mirror", mirror, mirror.Clamped());
        var audio = PointerConfig.Audio(config); Check("audio", audio, audio.Clamped());
        var pointerTools = PointerConfig.PointerTools(config); Check("pointerTools", pointerTools, pointerTools.Clamped());
        var windowTools = PointerConfig.WindowTools(config); Check("windowTools", windowTools, windowTools.Clamped());
        var zoomTools = PointerConfig.ZoomTools(config); Check("zoomTools", zoomTools, zoomTools.Clamped());
        var teleprompter = PointerConfig.Teleprompter(config); Check("teleprompter", teleprompter, teleprompter.Clamped());
        return out_;
    }

    private static string Reason(Exception e) => e switch
    {
        JsonException j when j.Path is { Length: > 0 } p && p != "$" => $"\"{p.TrimStart('$', '.')}\" has the wrong kind of value",
        JsonException => "it is not valid JSON",
        _ => e.Message.TrimEnd('.'),
    };
}
