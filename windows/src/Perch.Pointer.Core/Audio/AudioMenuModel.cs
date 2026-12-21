namespace Perch.Pointer.Core.Audio;

public sealed record AudioMenuRow(string Uid, string Title, bool IsDefault, bool IsMuted, MuteControl MuteControl);

public sealed record AudioMenuModel(
    IReadOnlyList<AudioMenuRow> Outputs,
    IReadOnlyList<AudioMenuRow> Inputs,
    string? HiddenDefaultOutput = null,
    string? HiddenDefaultInput = null)
{
    public static AudioMenuModel Empty { get; } = new(Array.Empty<AudioMenuRow>(), Array.Empty<AudioMenuRow>());

    public static AudioMenuModel Make(IReadOnlyList<AudioDevice> devices, string? defaultOutput, string? defaultInput, AudioSettings settings)
    {
        if (!settings.Enabled) return Empty;
        var s = settings.Clamped();
        var hidden = s.HiddenDevices.ToHashSet(StringComparer.Ordinal);

        (List<AudioMenuRow> Rows, string? HiddenDefault) Build(AudioScope scope, string? defUid, List<string> muted)
        {
            var mutedSet = muted.ToHashSet(StringComparer.Ordinal);
            var rows = new List<AudioMenuRow>();
            string? hiddenDefault = null;
            foreach (var d in devices)
            {
                if (!d.Has(scope)) continue;
                if (hidden.Contains(d.Uid))
                {
                    if (d.Uid == defUid) hiddenDefault = d.Name;
                    continue;
                }
                rows.Add(new AudioMenuRow(d.Uid, d.Name, d.Uid == defUid, mutedSet.Contains(d.Uid), d.MuteControlFor(scope)));
            }
            return (rows, hiddenDefault);
        }

        var (outputs, hiddenOut) = Build(AudioScope.Output, defaultOutput, s.MutedOutputs);
        var (inputs, hiddenIn) = Build(AudioScope.Input, defaultInput, s.MutedInputs);
        return new AudioMenuModel(outputs, inputs, hiddenOut, hiddenIn);
    }
}
