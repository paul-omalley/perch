namespace Perch.Core.Devices;

/// <summary>A mouse as sync carries its name: what it is called, its maker and the names of its buttons (the Mac's <c>registry/&lt;id&gt;</c> item).</summary>
public sealed record DeviceNameEntry(string Kind, string Name, string Maker, IReadOnlyList<string> ButtonNames);

/// <summary>
/// What Backup and Sync need from the feature that keeps the list of known mice, without either knowing the other's project. The devices feature sets
/// <see cref="DeviceNames.Source"/> when it starts. Both calls are made on the UI thread.
/// </summary>
public interface IDeviceNameSource
{
    /// <summary>The names of the mice this PC knows (one entry for each, by the same kind strings the config uses).</summary>
    IReadOnlyList<DeviceNameEntry> Names();

    /// <summary>Give the mice this PC knows the names that arrived (a kind this PC does not know is skipped). Returns how many mice were renamed.</summary>
    int Apply(IReadOnlyList<DeviceNameEntry> arrived);
}

/// <summary>Where the features find each other. Set once, by the devices feature, when it starts.</summary>
public static class DeviceNames
{
    public static IDeviceNameSource? Source { get; set; }
}
