using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// What the devices area needs from the app (contract sections 9 and 15.1): the devices Perch knows, the bindings in the shared file format's JSON (the same shapes config.json holds), and the services the Devices
// and Buttons pages use (rename, forget with Undo). The pure module never sees the app's ButtonBinding or device registry, so it does the same sums as the Mac module (DevicesHost.swift) on the same shapes.
// Every method may be called from any thread; the app's implementation hops to the UI thread itself.

/// <summary>One control of a device (a button, a wheel notch, a Logitech control, a gesture) as the app lists it for the Buttons page.</summary>
public sealed record ControlFact(string Kind, int Value, string Name);

/// <summary>What the app knows about one device. The module adds binding counts and the pages and setting commands that apply.</summary>
public sealed class DeviceFact
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Maker { get; set; } = "";
    /// <summary><c>mouse</c>, <c>trackball</c>, <c>keyboard</c>, <c>trackpad</c> or <c>other</c>.</summary>
    public string Family { get; set; } = "mouse";
    public bool Connected { get; set; }
    /// <summary><c>usb</c>, <c>bluetooth</c>, <c>receiver</c>, <c>built-in</c>, <c>hid++</c>: how it reaches this computer when that is known.</summary>
    public string? Transport { get; set; }
    public bool Registered { get; set; } = true;
    public bool BuiltIn { get; set; }
    public bool Renamable { get; set; }
    public bool Forgettable { get; set; }
    public int? VendorId { get; set; }
    public int? ProductId { get; set; }
    public int? BatteryPercent { get; set; }
    public bool? Charging { get; set; }
    public string? Firmware { get; set; }
    public List<string> Pages { get; set; } = new();
    public List<ControlFact> Controls { get; set; } = new();
    public bool HasOwnSettings { get; set; }
    public List<string> Notes { get; set; } = new();

    public DeviceFact Clone() { var c = (DeviceFact)MemberwiseClone(); c.Pages = Pages.ToList(); c.Controls = Controls.ToList(); c.Notes = Notes.ToList(); return c; }
}

/// <summary>The bindings in the shared file format: the top-level <c>bindings</c> and the <c>profiles</c> (each <c>{device?, app?, appName?, bindings:[...]}</c>).</summary>
public sealed class BindingSnapshot
{
    public List<JsonNode> Base { get; set; } = new();
    public List<JsonNode> Profiles { get; set; } = new();

    public BindingSnapshot() { }
    public BindingSnapshot(IEnumerable<JsonNode> baseList, IEnumerable<JsonNode> profiles) { Base = baseList.Select(n => n.DeepClone()).ToList(); Profiles = profiles.Select(n => n.DeepClone()).ToList(); }
    public BindingSnapshot Clone() => new(Base, Profiles);
    public bool SameAs(BindingSnapshot o) => Same(Base, o.Base) && Same(Profiles, o.Profiles);
    public static bool Same(IReadOnlyList<JsonNode> a, IReadOnlyList<JsonNode> b) => a.Count == b.Count && a.Zip(b).All(p => p.First.ToJsonString() == p.Second.ToJsonString());
}

/// <summary>What an edit of the bindings did, as the module describes it.</summary>
public sealed class BindingEdit
{
    /// <summary>The whole new base list, or null when it did not change.</summary>
    public List<JsonNode>? NewBase { get; init; }
    /// <summary>The whole new profile list, or null when it did not change. Either one set means "write".</summary>
    public List<JsonNode>? NewProfiles { get; init; }
    public required JsonObject Data { get; init; }
    /// <summary>When set, the app offers Undo for the edit with this message, as its pages do.</summary>
    public string? UndoMessage { get; init; }
    /// <summary>For <c>binding.changed</c>: <c>{action, id, device?, app?}</c> for each binding that changed.</summary>
    public List<JsonObject> Changes { get; init; } = new();
    public bool Writes => NewBase != null || NewProfiles != null;
}

/// <summary>Which device last sent a press and which app is in front, for <c>profile active</c>.</summary>
public sealed record ActiveContext(string? App = null, string? AppName = null, string? Device = null, bool Paused = false);

/// <summary>A keyboard's keymap as the app holds it (read only): layers of rows of key labels.</summary>
public sealed record KeymapInfo(string Board, string Name, int Layers, int Rows, int Columns, IReadOnlyList<IReadOnlyList<IReadOnlyList<string?>>> Keys);

public enum KeymapKind { Keymap, NotAvailable, UnknownBoard }

public sealed record KeymapResult(KeymapKind Kind, KeymapInfo? Info = null, string? Reason = null)
{
    public static KeymapResult Of(KeymapInfo info) => new(KeymapKind.Keymap, info);
    public static KeymapResult NotAvailable(string reason) => new(KeymapKind.NotAvailable, null, reason);
    public static readonly KeymapResult Unknown = new(KeymapKind.UnknownBoard);
}

/// <summary>What forgetting a device removed.</summary>
public sealed record ForgetOutcome(string Name, bool RemovedSettings, int RemovedBindings, int RemovedProfiles);

public interface IDevicesHost
{
    /// <summary>Every device the app knows (connected, configured, registered), in no particular order. Throws an <see cref="ApiFailure"/> when the registry cannot be read.</summary>
    IReadOnlyList<DeviceFact> Devices();
    /// <summary>The bindings in the shared file format.</summary>
    BindingSnapshot Bindings();
    /// <summary>The saved macros as (id, name), for <c>{kind:"macro", target}</c> and for naming a macro action.</summary>
    IReadOnlyList<(string Id, string Name)> Macros();
    /// <summary>
    /// Change the bindings on the UI thread through the same host call the Buttons page uses (one config change; the file, sync, the revision and <c>setting.changed</c> follow from that).
    /// <paramref name="body"/> sees the current bindings and says what to do (it throws an <see cref="ApiFailure"/> to refuse); with <paramref name="apply"/> false nothing is written (a dry run).
    /// </summary>
    BindingEdit EditBindings(string source, bool apply, Func<BindingSnapshot, BindingEdit> body);
    /// <summary>Rename a device as the Devices page does. With <paramref name="apply"/> false only checks.</summary>
    void RenameDevice(string id, string name, string source, bool apply);
    /// <summary>Forget a device with the Devices page's own service and Undo. With <paramref name="apply"/> false it reports what would go.</summary>
    ForgetOutcome ForgetDevice(string id, string source, bool apply);
    /// <summary>Turns a shortcut written as text (<c>ctrl+alt+t</c>) into the members a shortcut action stores (<c>keyCode</c>, <c>modifiers</c> on the Mac; <c>target</c> on Windows), or null when it cannot be read.</summary>
    JsonObject? ParseShortcut(string text);
    /// <summary>The text for a stored shortcut action, or null when it has no key this platform can name.</summary>
    string? DescribeShortcut(JsonNode action);
    /// <summary>Why a stored action cannot run on this platform, or null when it can.</summary>
    string? ActionSupport(JsonNode action);
    /// <summary>The app in front and the device that last sent a press.</summary>
    ActiveContext ActiveContext();
    /// <summary>The keymap of a keyboard, when the app holds it.</summary>
    KeymapResult Keymap(string board);
    /// <summary>Whether this app holds keyboard keymaps at all: null when it does, else why not (for <c>/v2/capabilities</c>).</summary>
    string? KeymapSupport();
    /// <summary>An app as this computer names it, for a profile: a bundle id on the Mac, a program name such as <c>chrome.exe</c> on Windows. Null when the text is not one here.</summary>
    string? NormaliseApp(string text);
    /// <summary>An example of what <see cref="NormaliseApp"/> accepts, for messages.</summary>
    string AppExample { get; }
}
