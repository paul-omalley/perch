using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.Audio;

/// <summary>
/// The audio device switcher's settings: whether it is on, whether Perch keeps a muted device muted, and the devices it hides or keeps muted.
/// Devices are named by their stable system ID, never by a volatile numeric index.
/// </summary>
public sealed class AudioSettings : IEquatable<AudioSettings>
{
    public bool Enabled { get; set; } = true;
    public bool KeepMuted { get; set; } = true;
    public List<string> HiddenDevices { get; set; } = new();
    public List<string> MutedOutputs { get; set; } = new();
    public List<string> MutedInputs { get; set; } = new();
    /// <summary>The MIC LIVE / MUTED corner pill.</summary>
    public bool MicPill { get; set; }
    /// <summary>Optional held shortcuts for push-to-talk and push-to-mute (Mac virtual key codes and modifier names).</summary>
    public int? TalkKeyCode { get; set; }
    public List<string> TalkModifiers { get; set; } = new();
    public int? MuteKeyCode { get; set; }
    public List<string> MuteModifiers { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public AudioSettings() { }

    public AudioSettings(bool enabled = true, bool keepMuted = true, List<string>? hiddenDevices = null, List<string>? mutedOutputs = null, List<string>? mutedInputs = null)
    {
        Enabled = enabled;
        KeepMuted = keepMuted;
        HiddenDevices = hiddenDevices ?? new();
        MutedOutputs = mutedOutputs ?? new();
        MutedInputs = mutedInputs ?? new();
    }

    public AudioSettings Clone() => new(Enabled, KeepMuted, new List<string>(HiddenDevices), new List<string>(MutedOutputs), new List<string>(MutedInputs))
    {
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
        MicPill = MicPill, TalkKeyCode = TalkKeyCode, TalkModifiers = new List<string>(TalkModifiers),
        MuteKeyCode = MuteKeyCode, MuteModifiers = new List<string>(MuteModifiers),
    };

    /// <summary>The same settings with no empty ID and no repeated ID (the first of each stays, in its place).</summary>
    public AudioSettings Clamped()
    {
        static List<string> Clean(List<string> uids)
        {
            var seen = new HashSet<string>(StringComparer.Ordinal);
            return uids.Where(u => !string.IsNullOrEmpty(u) && seen.Add(u)).ToList();
        }
        var copy = Clone();
        copy.HiddenDevices = Clean(HiddenDevices);
        copy.MutedOutputs = Clean(MutedOutputs);
        copy.MutedInputs = Clean(MutedInputs);
        return copy;
    }

    public bool Equals(AudioSettings? other) =>
        other != null
        && Enabled == other.Enabled
        && KeepMuted == other.KeepMuted
        && HiddenDevices.SequenceEqual(other.HiddenDevices, StringComparer.Ordinal)
        && MutedOutputs.SequenceEqual(other.MutedOutputs, StringComparer.Ordinal)
        && MutedInputs.SequenceEqual(other.MutedInputs, StringComparer.Ordinal)
        && MicPill == other.MicPill
        && TalkKeyCode == other.TalkKeyCode && TalkModifiers.SequenceEqual(other.TalkModifiers, StringComparer.Ordinal)
        && MuteKeyCode == other.MuteKeyCode && MuteModifiers.SequenceEqual(other.MuteModifiers, StringComparer.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as AudioSettings);

    public override int GetHashCode() => HashCode.Combine(Enabled, KeepMuted, HiddenDevices.Count, MutedOutputs.Count, MutedInputs.Count);
}
