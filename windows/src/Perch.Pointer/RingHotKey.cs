using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// The cursor ring's shortcut that turns it on and off (the same action as the tray menu and the Home switch). The setting holds a Mac key
/// code and modifier names, shared with the Mac; <see cref="HotKeySpec"/> turns them into a Windows hotkey (Option is Alt, Command is the
/// Windows key). <see cref="Apply"/> is called on every config change, so a shortcut changed here or by a sync is picked up. It must be made
/// and used on the UI thread. <see cref="Dispose"/> gives the key back.
/// </summary>
internal sealed class RingHotKey : IDisposable
{
    private readonly GlobalHotKey hotKey = new();
    private HotKeySpec? registered, refused;

    /// <summary>Why the shortcut did not take (another program has it), or null.</summary>
    public string? Problem { get; private set; }

    public RingHotKey(Action toggle) { hotKey.Pressed += toggle; }

    public void Apply(RingSettings s)
    {
        var wanted = HotKeySpec.From(s.ToggleKeyCode, s.ToggleModifiers);
        switch (HotKeyPlanner.Plan(wanted, registered, refused))
        {
            case HotKeyAction.Unregister:
                hotKey.Unregister(); registered = null; refused = null; Problem = null;
                break;
            case HotKeyAction.Register:
                if (hotKey.Register(wanted!.Value.Modifiers, wanted.Value.Vk)) { registered = wanted; refused = null; Problem = null; }
                else { registered = null; refused = wanted; Problem = HotKeyPlanner.ProblemText(hotKey.LastError); }
                break;
            default:
                if (wanted == null) { refused = null; Problem = null; }
                break;
        }
    }

    public void Dispose() => hotKey.Dispose();
}
