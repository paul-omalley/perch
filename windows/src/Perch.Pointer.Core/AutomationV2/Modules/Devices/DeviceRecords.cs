using System.Globalization;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

// The device shapes (contract section 9, resources.schema.json#/$defs/device), built from what the app knows (DeviceFact) and the bindings. Pure. Mirrors DeviceRecords.swift.

public static class DeviceRecords
{
    public static readonly string[] Families = { "mouse", "trackball", "keyboard", "trackpad", "other" };

    private static JsonNode? Hex4(int? n) => n is { } v ? JsonValue.Create(v.ToString("x4", CultureInfo.InvariantCulture)) : null;

    private static List<(BindingScope Scope, string? AppName, List<JsonNode> Bindings)> ProfilesOf(string id, BindingSnapshot snap) => BindingTable.Scopes(snap).Where(s => s.Scope.Device == id).ToList();

    public static int BindingCount(string id, BindingSnapshot snap) => ProfilesOf(id, snap).Sum(p => p.Bindings.Count);
    public static int AppProfileCount(string id, BindingSnapshot snap) => ProfilesOf(id, snap).Count(p => p.Scope.App != null);

    /// <summary>The device as <c>device list</c> prints it.</summary>
    public static JsonObject ListEntry(DeviceFact f, BindingSnapshot snap)
    {
        var n = BindingCount(f.Id, snap);
        JsonNode? battery = null;
        if (f.BatteryPercent is { } p) { var b = new JsonObject { ["percent"] = p }; if (f.Charging is { } c) b["charging"] = c; battery = b; }
        return new JsonObject
        {
            ["id"] = f.Id, ["name"] = f.Name, ["maker"] = f.Maker, ["family"] = f.Family, ["connected"] = f.Connected, ["state"] = f.Connected ? "connected" : "not-connected", ["transport"] = f.Transport,
            ["registered"] = f.Registered, ["builtIn"] = f.BuiltIn, ["vendorId"] = Hex4(f.VendorId), ["productId"] = Hex4(f.ProductId), ["battery"] = battery, ["firmware"] = f.Firmware,
            ["pages"] = Jx.Strings(f.Pages), ["hasOwnSettings"] = f.HasOwnSettings, ["hasOwnBindings"] = n > 0, ["bindingCount"] = n, ["appProfileCount"] = AppProfileCount(f.Id, snap),
            ["canRename"] = f.Renamable, ["canForget"] = f.Forgettable,
        };
    }

    /// <summary>Everything the app knows about the device: the list entry plus its controls (each with the all-apps binding it has, if any), its app profiles and where its settings are.</summary>
    public static JsonObject Show(DeviceFact f, BindingSnapshot snap, ActionContext ctx)
    {
        var o = ListEntry(f, snap);
        var own = BindingTable.Records(snap).Where(r => r.Scope == new BindingScope(f.Id, null)).ToList();
        var controls = new JsonArray();
        foreach (var c in f.Controls)
        {
            var t = new TriggerRef(c.Kind, c.Value);
            var e = new JsonObject { ["trigger"] = BindingTable.TriggerView(t, f.Controls), ["hardwareId"] = BindingCodec.HardwareId(t) };
            if (own.FirstOrDefault(r => r.Trigger == t) is { } r)
            {
                e["bindingId"] = r.Id;
                e["action"] = BindingCodec.ActionView(r.Stored["action"] ?? new JsonObject { ["kind"] = "none" }, ctx)["title"]?.DeepClone();
            }
            controls.Add(e);
        }
        o["controls"] = controls;
        o["apps"] = new JsonArray(ProfilesOf(f.Id, snap).Where(p => p.Scope.App != null).Select(p => (JsonNode?)new JsonObject
        {
            ["id"] = BindingCodec.ProfileId(f.Id, p.Scope.App), ["app"] = p.Scope.App, ["appName"] = p.AppName, ["bindingCount"] = p.Bindings.Count,
        }).ToArray());
        o["settings"] = new JsonObject { ["scope"] = "device", ["device"] = f.Id, ["command"] = $"perch setting list --device {f.Id}", ["hasOwn"] = f.HasOwnSettings };
        o["notes"] = Jx.Strings(f.Notes);
        return o;
    }

    /// <summary>The payload of <c>device.connected</c>, <c>device.disconnected</c> and <c>device.changed</c>: the device's id (the same string the config uses), name and family.</summary>
    public static JsonObject EventDevice(string id, string name, string? family)
    {
        var o = new JsonObject { ["id"] = id, ["name"] = name };
        if (family != null) o["family"] = family;
        return o;
    }

    /// <summary>The family word for a device kind id when the host has nothing better.</summary>
    public static string FamilyOf(string id, bool isTrackball = false) => id == "trackpad" ? "trackpad" : id.StartsWith("kbd-", StringComparison.Ordinal) ? "keyboard" : isTrackball ? "trackball" : "mouse";
}
