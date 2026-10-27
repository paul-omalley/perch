using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>One setting at one scope: the canonical key, and the device whose value it is (null for the shared value, and for a per-computer key).</summary>
public readonly record struct SettingRef(string Key, string? Device = null);

/// <summary>What a setting holds now. Value null is unset. IsOwn is false when a device has no value of its own and shows the shared one.</summary>
public readonly record struct SettingReading(JsonNode? Value, bool IsOwn = true);

/// <summary>One change of a batch. A null value unsets the key (or puts it back to its default).</summary>
public readonly record struct SettingChange(SettingRef Ref, JsonNode? Value);

public readonly record struct SettingApplied(SettingRef Ref, JsonNode? Previous, JsonNode? Value, bool Changed);

/// <summary>What the settings area needs from the app (docs/cli-api-v2.md section 15.1). The Windows app implements it over PerchEngine.UpdateConfig, AppearanceSettings and the Sync services; tests use a fake.</summary>
public interface ISettingsHost
{
    /// <summary>True when the platform's own config observer bumps the revision and raises setting.changed for every config write. False: the module does both after Apply.</summary>
    bool RaisesConfigEvents { get; }
    /// <summary>Whether ResetAll exists on this platform (wholeConfigReset).</summary>
    bool SupportsResetAll { get; }
    /// <summary>The devices a per-device value can be given for, or null when the host cannot tell.</summary>
    IReadOnlyList<string>? DeviceIds();
    /// <summary>The current values, in the same order. Null when the UI thread did not answer in time (busy).</summary>
    IReadOnlyList<SettingReading>? Read(IReadOnlyList<SettingRef> refs);
    /// <summary>Whether a secret has a value.</summary>
    bool? IsSet(string key);
    /// <summary>Writes every change or none, in one config update. Returns the previous and new value of each.</summary>
    (IReadOnlyList<SettingApplied>? Applied, Failure? Failure) Apply(IReadOnlyList<SettingChange> changes, string source);
    /// <summary>Saves a whole copy of the config before a destructive change, and says where, or null.</summary>
    string? SaveSafetyCopy(string label);
    (JsonObject? Result, Failure? Failure) ResetAll(string source);
}
