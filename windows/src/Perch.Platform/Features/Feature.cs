using System.Windows;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Input;
using Wpf.Ui.Controls;

namespace Perch.Platform.Features;

public enum DeviceClass { Mouse, Keyboard }

public enum StatusTone { Neutral, Good, Warning, Bad, Info }

/// <summary>A device a feature knows about and wants shown on the Home page.</summary>
public sealed class DeviceInfo
{
    /// <summary>The device kind string used in the config (for example "istPro", "mxMaster3S", "kbd-4f57-4110").</summary>
    public required string Kind { get; init; }
    public required string Title { get; init; }
    public DeviceClass Class { get; init; } = DeviceClass.Mouse;
    /// <summary>One line under the title: how it is connected, battery, firmware.</summary>
    public string? Subtitle { get; init; }
    /// <summary>A short status for the chip on the card ("Connected", "Asleep", "Not found").</summary>
    public string Status { get; init; } = "Connected";
    public StatusTone Tone { get; init; } = StatusTone.Good;
    /// <summary>The feature that owns this device (its <see cref="IPerchFeature.Id"/>).</summary>
    public string Feature { get; init; } = "";
    /// <summary>
    /// For a keyboard with a built-in pointing device (a Keyball's trackball): the device kind of that pointing device (<c>usb-5957-0100</c>).
    /// The shell then shows the two as one device, with the keyboard's pages and the pointing device's pages (Buttons, Pointer, Effects and so on),
    /// and does not list the pointing device on its own. Bindings and settings stay under each kind, so the config does not change.
    /// </summary>
    public string? PointerKind { get; init; }
    /// <summary>
    /// Optional picture for devices the shell has no photo of (a keyboard drawn from its layout, for example). Called with the height
    /// in device-independent pixels the shell wants; returns a fresh element each time (an element cannot be shown twice) or null.
    /// Called on the UI thread, so keep it cheap. Colours must come from theme resources so it works in light and dark.
    /// </summary>
    public Func<double, System.Windows.FrameworkElement?>? Art { get; init; }
    /// <summary>A card Home shows because this device has just been found and wants a decision ("New mouse found", "New keyboard found"), or null.</summary>
    public DeviceNotice? Notice { get; init; }
}

/// <summary>A prompt about a device that has just turned up. Home shows it as a card with these buttons, and shows nothing when no device has one.</summary>
public sealed class DeviceNotice
{
    public required string Heading { get; init; }
    public required string Body { get; init; }
    public required IReadOnlyList<DeviceNoticeAction> Actions { get; init; }
}

/// <summary>One button on a <see cref="DeviceNotice"/>.</summary>
public sealed class DeviceNoticeAction
{
    public required string Title { get; init; }
    /// <summary>The main button of the card.</summary>
    public bool Accent { get; init; }
    /// <summary>The button opens the device's own pages (Home does that), after <see cref="Run"/>.</summary>
    public bool OpensDevice { get; init; }
    /// <summary>What the button does. Runs on the UI thread; returns a line to show on the card afterwards (a problem, or what was saved), or null.</summary>
    public required Func<Task<string?>> Run { get; init; }
}

/// <summary>A feature that can hide devices the person did not want, and bring them back ("N ignored devices: offer again").</summary>
public interface IHiddenDevices
{
    int HiddenCount { get; }
    void ShowHiddenAgain();
}

/// <summary>What a page is told when it is built.</summary>
public sealed class PageContext
{
    public required IPerchHost Host { get; init; }
    /// <summary>The device the page is shown for (null for global pages).</summary>
    public DeviceInfo? Device { get; init; }
    /// <summary>Ask the shell to show another page by id.</summary>
    public required Action<string> Navigate { get; init; }
    /// <summary>Ask the shell to show a page and then scroll to one of its rows and light it (the row's Search anchor), or null if the shell cannot.</summary>
    public Action<string, string?>? NavigateToAnchor { get; init; }
}

/// <summary>One page in the sidebar. Build it in code; it is rebuilt each time the page is shown, so it always starts fresh.</summary>
public abstract class PerchPage
{
    /// <summary>A unique id such as "buttons", "via.keys", "sync".</summary>
    public abstract string Id { get; }
    public abstract string Title { get; }
    public abstract SymbolRegular Icon { get; }
    /// <summary>Lower comes first in the sidebar.</summary>
    public virtual int Order => 100;
    /// <summary>A short line under the title.</summary>
    public virtual string? Subtitle => null;
    public abstract FrameworkElement Build(PageContext ctx);
    /// <summary>Called when the page leaves the screen, so it can stop timers and unhook events.</summary>
    public virtual void Closed() { }
}

/// <summary>A feature plugs into Perch with this: it starts background work, names devices, and offers pages.</summary>
public interface IPerchFeature
{
    string Id { get; }
    /// <summary>Called once, on the UI thread, after the engine is ready. Start background work here, return quickly.</summary>
    void Start(IPerchHost host);
    /// <summary>Called on exit. Put every device back as it was.</summary>
    void Stop();
    /// <summary>The devices this feature knows right now. Raise <see cref="DevicesChanged"/> when the list changes.</summary>
    IReadOnlyList<DeviceInfo> Devices();
    event Action? DevicesChanged;
    /// <summary>Pages shown for a device this feature owns, after the built-in Buttons page.</summary>
    IEnumerable<PerchPage> PagesFor(DeviceInfo device);
    /// <summary>Pages that are not about one device (Backup and Sync, for example).</summary>
    IEnumerable<PerchPage> GlobalPages();
}

/// <summary>Carries out an action kind a feature owns (scroll mode, haptic, gesture). Called when the control goes down and up.</summary>
public interface IFeatureActionHandler
{
    /// <summary>The <see cref="ActionSpec.Kind"/> this handler runs.</summary>
    string Kind { get; }
    void Down(ActionSpec action, TriggerEvent source);
    void Up(ActionSpec action, TriggerEvent source);
    /// <summary>The release will not come (pause, a lost device, exit). Most handlers treat that as a release.</summary>
    void Cancel(ActionSpec action, TriggerEvent source) => Up(action, source);
}

/// <summary>What the app gives every feature. Implemented by the engine.</summary>
public interface IPerchHost
{
    AppConfig Config { get; }
    /// <summary>Replace the config (a feature edited its own part), saving it unless told not to. Raises <see cref="ConfigChanged"/>.</summary>
    void UpdateConfig(AppConfig config, bool save = true);
    event Action? ConfigChanged;

    string ConfigPath { get; }
    /// <summary>Folder for the feature's own files (caches, history). Created on demand.</summary>
    string DataDir { get; }

    string? CurrentApp { get; }
    event Action<string?>? AppChanged;

    bool IsPaused { get; }
    void SetPaused(bool paused);
    event Action? PausedChanged;

    /// <summary>
    /// Windows woke from sleep, the session was unlocked or reconnected, or a device dropped out from under a feature. Features that
    /// hold a pointer, a button or a device control must let go of it (a release that never arrives would leave it held).
    /// Raised on the UI thread.
    /// </summary>
    event Action? SystemResumed;

    /// <summary>
    /// Ask for <see cref="RawMouseMove"/> events (they are only produced while something wants them, because every mouse report would
    /// otherwise be processed). Dispose the returned handle when you are done. Safe to call from any thread.
    /// </summary>
    IDisposable RequestRawMouseMoves();

    /// <summary>
    /// Count-only access to key presses of the chosen keyboards (device kinds such as "kbd-4f57-4110"), for the Health page's key use.
    /// The sink gets one <see cref="KeyPress"/> per key down or up, on the UI thread, and must return quickly and keep only totals:
    /// never the order of keys, never text (the one exception is the macro recorder, which asks for every keyboard with kind <c>"*"</c> while the person has pressed Record, and shows that it is recording). Nothing is delivered while a password field has the keyboard focus or when that cannot be
    /// determined. Nothing is read from the keyboard until this is called; dispose the handle to stop. Call on the UI thread.
    /// </summary>
    IDisposable RequestKeyPresses(IReadOnlyCollection<string> kinds, Action<KeyPress> sink);

    /// <summary>The bindings in force for a device in the current app, planned for Windows.</summary>
    PlannedBindings Resolved(string? device);
    /// <summary>The bindings with no modifier keys taken into account: what a device is programmed from.</summary>
    PlannedBindings PlainResolved(string? device) => Resolved(device);

    /// <summary>Report a button, wheel notch or other trigger from a device the feature reads itself (a Logitech control, say).</summary>
    void Fire(TriggerEvent e);

    /// <summary>Make an action kind runnable. Register the planner too (<see cref="ActionPlanner.RegisterKind"/>).</summary>
    void RegisterActionHandler(IFeatureActionHandler handler);

    /// <summary>Plug into the low-level pointer hook (see <see cref="IPointerFilter"/>).</summary>
    void AddPointerFilter(IPointerFilter filter);
    void RemovePointerFilter(IPointerFilter filter);

    /// <summary>Raw mouse movement in the mouse's own counts, on the UI thread: device kind (or null), dx, dy.</summary>
    event Action<string?, int, int>? RawMouseMove;

    /// <summary>The device kind of the mouse that was last active (null if unknown or long ago).</summary>
    string? RecentMouse { get; }

    /// <summary>Run on the UI thread.</summary>
    void RunOnUi(Action action);

    ISecretStore Secrets { get; }

    /// <summary>Tell the shell the Home page should refresh (device status changed).</summary>
    void NotifyStatusChanged();

    /// <summary>Cross-feature hook for Actions Ring / Gesture hover ticks.</summary>
    void RegisterHaptics(Func<string?, bool> hasHaptics, Action<string?, int> playHaptic) { }
    bool HasHaptics(string? deviceKind) => false;
    void PlayHaptic(string? deviceKind, int waveform) { }
    /// <summary>Run one instant action (such as an Actions Ring slot) through the engine.</summary>
    string? RunOnce(ActionSpec action) => null;
    /// <summary>Notify features (such as Actions Ring) when a device drops or cancels a held trigger.</summary>
    void InterruptTrigger(Perch.Core.Config.Trigger trigger) { }
    event Action<Perch.Core.Config.Trigger>? TriggerInterrupted { add { } remove { } }
    /// <summary>Register the priority Hyper key hook callbacks (key swallow + mouse-down chord detector).</summary>
    void SetHyperKeyHook(Func<ushort, uint, uint, bool, bool>? onKey, Action? onMouseDown) { }
    /// <summary>Cross-feature hook for Desk KVM Easy-Switch host listing and opt-in host switching.</summary>
    void RegisterEasySwitch(Func<IReadOnlyList<EasySwitchDeviceSnapshot>> listDevices, Func<int, string?, bool, Task<(bool Ok, string Message)>> switchHost) { }
    IReadOnlyList<EasySwitchDeviceSnapshot> EasySwitchDevices() => Array.Empty<EasySwitchDeviceSnapshot>();
    Task<(bool Ok, string Message)> SwitchEasySwitchHostAsync(int hostIndex, string? deviceKind, bool allowHostSwitch) =>
        Task.FromResult((false, "No Logitech Easy-Switch device is connected."));
}

/// <summary>Snapshot of one Logitech Easy-Switch channel exposed across feature boundaries.</summary>
public sealed record EasySwitchHostSnapshot(int Index, bool Paired, string BusTitle, string? Name);

/// <summary>Snapshot of a connected Logitech device that supports Easy-Switch.</summary>
public sealed record EasySwitchDeviceSnapshot(string Kind, string Name, int Count, int Current, IReadOnlyList<EasySwitchHostSnapshot> Hosts);

/// <summary>One key going down or up on a keyboard Perch was asked to count. <c>Usage</c> is the USB HID keyboard usage (0x04 is A).</summary>
public readonly record struct KeyPress(string Kind, int Usage, bool Down, ulong TimeNanoseconds);
