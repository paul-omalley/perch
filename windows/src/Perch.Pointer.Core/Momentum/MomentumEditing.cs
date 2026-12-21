namespace Perch.Pointer.Core.Momentum;

/// <summary>Editing rules for Momentum presets, tuning sliders, and exclusion app lists.</summary>
public static class MomentumEditing
{
    public static readonly IReadOnlyList<MomentumPreset> PresetChoices = new[]
    {
        MomentumPreset.LightBall, MomentumPreset.HeavyBall, MomentumPreset.Silky, MomentumPreset.Custom,
    };

    public static double Quantised(double value) => Math.Round(value * 100.0) / 100.0;

    public static MomentumPreset DisplayedPreset(this MomentumTuning tuning) =>
        PresetChoices.Contains(tuning.Preset) ? tuning.Preset : MomentumPreset.Custom;

    public static void Choose(this MomentumTuning tuning, MomentumPreset preset)
    {
        if (preset == MomentumPreset.Custom) { tuning.Preset = MomentumPreset.Custom; return; }
        var p = MomentumTuning.ForPreset(preset);
        tuning.Preset = p.Preset;
        tuning.Glide = p.Glide;
        tuning.Firmness = p.Firmness;
        tuning.Sensitivity = p.Sensitivity;
    }

    public static void MoveGlide(this MomentumTuning tuning, double value) => Move(tuning, () => tuning.Glide, v => tuning.Glide = v, value);
    public static void MoveFirmness(this MomentumTuning tuning, double value) => Move(tuning, () => tuning.Firmness, v => tuning.Firmness = v, value);
    public static void MoveSensitivity(this MomentumTuning tuning, double value) => Move(tuning, () => tuning.Sensitivity, v => tuning.Sensitivity = v, value);

    private static void Move(MomentumTuning tuning, Func<double> get, Action<double> set, double value)
    {
        if (double.IsNaN(value) || double.IsInfinity(value)) return;
        var v = Quantised(Math.Clamp(value, 0, 1));
        if (v.Equals(Quantised(get()))) return;
        set(v);
        tuning.Preset = MomentumPreset.Custom;
    }

    public static MomentumSettings? Stored(this MomentumSettings settings) =>
        settings.Equals(new MomentumSettings()) ? null : settings;
}
