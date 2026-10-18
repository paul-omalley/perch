using Perch.Core.Config;

namespace Perch.Sync.Core;

public enum FindingTone { Good, Info, Warning }

public sealed record HealthFinding(FindingTone Tone, string Title, string Detail);

/// <summary>
/// Checks over the shared config that need no device: they say whether what is set up for a device makes sense. (The device-side
/// measurements, battery and report rate, are in DeviceHealth.cs.)
/// </summary>
public static class ConfigHealth
{
    public static List<HealthFinding> Check(AppConfig config, string device)
    {
        var findings = new List<HealthFinding>();
        var inForce = config.Resolve(device, null).Count;
        findings.Add(inForce == 0
            ? new HealthFinding(FindingTone.Info, "No buttons are set up", "Nothing is mapped for this device yet, so its buttons do what Windows does with them.")
            : new HealthFinding(FindingTone.Good, $"{inForce} {(inForce == 1 ? "button is" : "buttons are")} set up", "That counts the shared buttons and this device's own."));

        // The same control twice in one list: only the first counts, so the second does nothing.
        foreach (var (name, list) in Lists(config, device))
        {
            var dupes = list.GroupBy(b => b.Trigger).Where(g => g.Count() > 1).ToList();
            foreach (var g in dupes)
                findings.Add(new HealthFinding(FindingTone.Warning, $"{ControlCatalog.Title(g.Key, device)} is set twice in {name}", "Only the first one is used. Remove the other in Buttons."));
        }

        // A shortcut chosen on the Mac that has no Windows keys behind it.
        foreach (var (name, list) in Lists(config, device))
            foreach (var b in list.Where(b => b.Action.Kind == ActionKinds.Shortcut && string.IsNullOrWhiteSpace(b.Action.Target) && string.IsNullOrEmpty(b.Action.Preset)))
                findings.Add(new HealthFinding(FindingTone.Warning, $"{ControlCatalog.Title(b.Trigger, device)} has a shortcut that only works on the Mac ({name})",
                                               "It was chosen on a Mac and has no Windows keys. Pick the action again in Buttons."));

        foreach (var p in config.Profiles.Where(p => p.Device == device && p.Bindings.Count == 0 && p.App != null))
            findings.Add(new HealthFinding(FindingTone.Info, $"{p.AppName ?? p.App} has no buttons set", "This app has its own profile with nothing in it, so it does the same as everywhere else."));

        return findings;
    }

    private static IEnumerable<(string Name, List<ButtonBinding> List)> Lists(AppConfig config, string device)
    {
        yield return ("the shared buttons", config.Bindings);
        foreach (var p in config.Profiles.Where(p => p.Device == device))
            yield return (p.App == null ? "this device" : (p.AppName ?? p.App), p.Bindings);
    }
}
