using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// The global shortcuts of the presenting tools (Keep Awake, Hide Desktop, Focus Dim, Mirror and Keystrokes). Each runs the same toggle as the tray menu and the Home switch.
/// The settings hold a Mac key code and modifier names, shared with the Mac; <see cref="HotKeySpec"/> turns them into a Windows hotkey (Option is Alt, Command is the Windows
/// key). <see cref="Apply"/> is called on every config change, so a shortcut changed here or by a sync is picked up, one that is cleared is given back, and one Windows has
/// refused is not asked for again until it changes. Nothing has a default. It must be made and used on the UI thread; <see cref="Dispose"/> gives every key back.
/// </summary>
internal sealed class ToolHotKeys : IDisposable
{
    private sealed class Entry
    {
        public readonly GlobalHotKey Key = new();
        public readonly HotKeySlot Slot = new();
    }

    private readonly Dictionary<PresentingTool, Entry> entries = new();

    public ToolHotKeys(Action<PresentingTool> pressed)
    {
        foreach (var tool in PresentingShortcuts.All)
        {
            var entry = new Entry();
            var t = tool;
            entry.Key.Pressed += () => pressed(t);
            entries[tool] = entry;
        }
    }

    /// <summary>Why a tool's shortcut did not take (another program, or another Perch tool, has it), or null.</summary>
    public string? Problem(PresentingTool tool) => entries.TryGetValue(tool, out var e) ? e.Slot.Problem : null;

    public void Apply(Perch.Core.Config.AppConfig config)
    {
        var wanted = PresentingShortcuts.Wanted(PointerConfig.KeepAwake(config), PointerConfig.Desktop(config), PointerConfig.Mirror(config), PointerConfig.Keystrokes(config));
        foreach (var tool in PresentingShortcuts.All)
        {
            var e = entries[tool];
            try
            {
                e.Slot.Apply(wanted[tool],
                    spec => { var ok = e.Key.Register(spec.Modifiers, spec.Vk); return (ok, e.Key.LastError); },
                    () => e.Key.Unregister(),
                    PresentingShortcuts.ClashText(tool, wanted));
            }
            catch (Exception ex) { Log.Error($"Could not register the {PresentingShortcuts.Title(tool)} shortcut", ex); }
        }
    }

    public void Dispose() { foreach (var e in entries.Values) e.Key.Dispose(); }
}
