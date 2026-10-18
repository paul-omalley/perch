using Microsoft.Win32;
using Perch.Touchpad.Core;

namespace Perch.Touchpad;

/// <summary>Reads (never writes) Windows' own touchpad gesture settings, for the overlap warning.</summary>
internal static class SystemGestureReader
{
    /// <summary>Each setting that exists, as a number. A key or value that is missing or unreadable is simply left out, which counts as off.</summary>
    public static IReadOnlyDictionary<string, int> Read()
    {
        var found = new Dictionary<string, int>();
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(TouchpadSystemGestures.RegistryPath, writable: false);
            if (key == null) return found;
            foreach (var name in TouchpadSystemGestures.ValueNames)
            {
                try
                {
                    switch (key.GetValue(name))
                    {
                        case int i: found[name] = i; break;
                        case string s when int.TryParse(s, out var n): found[name] = n; break;
                    }
                }
                catch (Exception) { /* one unreadable value must not hide the others */ }
            }
        }
        catch (Exception) { /* no access, or no such key: nothing to compare with */ }
        return found;
    }
}
