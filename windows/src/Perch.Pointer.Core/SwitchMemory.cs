using System.Text.Json;

namespace Perch.Pointer.Core;

/// <summary>Which presenting switches were on, kept on this computer so the next start can turn them on again.</summary>
public sealed record SwitchMemory(bool HideDesktop = false, bool FocusDim = false)
{
    public static SwitchMemory Load(string path)
    {
        try { return JsonSerializer.Deserialize<SwitchMemory>(File.ReadAllText(path)) ?? new(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return new(); }
    }

    public void Save(string path)
    {
        try { File.WriteAllText(path, JsonSerializer.Serialize(this)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
