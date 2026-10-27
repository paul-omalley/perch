using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Pointer.PointerTools;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// The Windows app's side of the workspaces area of the automation API (contract section 15): what <see cref="IWorkspacesHost"/> needs, answered by the services the pages use
/// (<see cref="WorkspaceService"/>, <see cref="WindowNative"/>, the config through <see cref="IPerchHost"/>). Edits go through the same config path and the same Undo toast as an edit in
/// the app, so the config revision, the sync item and the events behave the same. Edits made in the app (or by sync or Undo) are noticed here and become workspace.changed events.
/// </summary>
public sealed class WorkspacesHostPart : IWorkspacesHost
{
    private readonly IPerchHost host;
    private readonly Action<string, JsonObject> publish;
    private readonly Func<string> revision;
    private readonly object gate = new();
    private int applying;
    private List<Workspace> last = new();

    /// <param name="publish">Publishes an event on the bus (type, data).</param>
    /// <param name="revision">The config revision now.</param>
    public WorkspacesHostPart(IPerchHost host, Action<string, JsonObject> publish, Func<string> revision)
    {
        this.host = host; this.publish = publish; this.revision = revision;
        try { last = WorkspaceApi.WithIds(WorkspaceStore.Read(host.Config)); } catch (Exception) { }
        host.ConfigChanged += OnConfigChanged;
    }

    private static WorkspaceService? Service => PointerFeature.Current?.Workspaces;

    // ---- the UI thread

    private T? OnUi<T>(Func<T> work) where T : class
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return null;
        if (dispatcher.CheckAccess()) return work();
        var tcs = new TaskCompletionSource<T?>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.BeginInvoke(() => { try { tcs.SetResult(work()); } catch (Exception e) { tcs.SetException(e); } });
        return tcs.Task.Wait(TimeSpan.FromSeconds(10)) ? tcs.Task.Result : null;
    }

    private T OnUiValue<T>(Func<T> work, T fallback) where T : struct
    {
        var r = OnUi(() => (object)work());
        return r is T t ? t : fallback;
    }

    // ---- events for what happens in the app

    private void OnConfigChanged()
    {
        List<Workspace> now;
        try { now = WorkspaceApi.WithIds(WorkspaceStore.Read(host.Config)); } catch (Exception) { return; }
        List<Workspace> before; bool quiet;
        lock (gate) { before = last; last = now; quiet = applying > 0; }
        if (quiet) return;
        foreach (var c in WorkspaceChangeEvents.Diff(before, now))
            publish("workspace.changed", new JsonObject { ["action"] = c.Action, ["id"] = c.Id, ["name"] = c.Name, ["revision"] = revision(), ["source"] = "ui" });
    }

    // ---- reading

    public IReadOnlyList<Workspace> Workspaces() => OnUi(() => WorkspaceApi.WithIds(WorkspaceStore.Read(host.Config))) ?? new List<Workspace>();

    public IReadOnlyList<WorkspaceDisplay> Displays()
    {
        var displays = WindowNative.Displays();
        var ids = WorkspaceDisplayIds.InOrder();
        return displays.Select((d, i) => new WorkspaceDisplay(i < ids.Count ? ids[i] : "d-" + d.Index.ToString("x12"), d)).ToList();
    }

    public IReadOnlyList<WindowFacts> OpenWindows() => WindowNative.OpenWindows().Where(w => WorkspaceCapture.Matchable(w.Facts, w.Frame)).Select(w => w.Facts).ToList();

    public bool? ProgramExists(string exe) => File.Exists(exe);

    public IReadOnlyList<string> MissingPermissions() => Array.Empty<string>();

    // ---- editing

    public WorkspaceEditOutcome Edit(string source, string? undo, Func<List<Workspace>, List<Workspace>?> change)
    {
        var outcome = OnUi(() =>
        {
            var live = WorkspaceApi.WithIds(WorkspaceStore.Read(host.Config));
            var next = change(live);
            if (next == null) return WorkspaceEditOutcome.Declined;
            if (live.Count == next.Count && live.Zip(next).All(p => WorkspaceApi.Same(p.First, p.Second))) return WorkspaceEditOutcome.Applied(live);
            lock (gate) applying++;
            try
            {
                if (undo != null)
                {
                    UndoableEdit.Do(host, undo, cfg =>
                    {
                        var before = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Workspaces }, cfg);
                        Write(cfg, next);
                        return before.Restore;
                    });
                }
                else
                {
                    var copy = UndoableEdit.Copy(host.Config);
                    Write(copy, next);
                    host.UpdateConfig(copy);
                }
            }
            finally { lock (gate) { applying--; last = WorkspaceApi.WithIds(WorkspaceStore.Read(host.Config)); } }
            return WorkspaceEditOutcome.Applied(next);
        });
        return outcome ?? WorkspaceEditOutcome.TimedOut;
    }

    /// <summary>Puts the list into the config the way the pages do (entries that could not be read at all are kept, after the others).</summary>
    private static void Write(Perch.Core.Config.AppConfig cfg, List<Workspace> next)
    {
        var edited = WorkspaceStore.Edit(cfg, list => { list.Clear(); list.AddRange(next.Select(w => w.Clone())); });
        cfg.Extra ??= new Dictionary<string, System.Text.Json.JsonElement>();
        cfg.Extra[WorkspaceStore.Section] = edited.Extra![WorkspaceStore.Section];
    }

    // ---- capture and windows

    public IReadOnlyList<CaptureCandidate>? CaptureCandidates() => OnUi(() => (IReadOnlyList<CaptureCandidate>)(Service?.CaptureCandidates() ?? new List<CaptureCandidate>()));

    public WorkspaceAppInfo? ResolveApp(string text)
    {
        var t = text.Trim();
        if (t.Length == 0) return null;
        if (Path.IsPathRooted(t) && t.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && File.Exists(t))
            return new WorkspaceAppInfo((SafeName(t) ?? WorkspaceCapture.NameFromExe(t)), t);
        var open = WindowNative.OpenWindows().Where(w => WorkspaceCapture.Matchable(w.Facts, w.Frame)).Select(w => w.Facts.ExePath).Where(p => !string.IsNullOrWhiteSpace(p)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var apps = open.Select(p => (Exe: p!, Name: SafeName(p!) ?? WorkspaceCapture.NameFromExe(p))).ToList();
        string Base(string p) => Path.GetFileNameWithoutExtension(p.Replace('\\', '/'));
        var exact = apps.Where(a => string.Equals(a.Name, t, StringComparison.OrdinalIgnoreCase) || string.Equals(Base(a.Exe), Path.GetFileNameWithoutExtension(t), StringComparison.OrdinalIgnoreCase)).ToList();
        if (exact.Count >= 1) return new WorkspaceAppInfo(exact[0].Name, exact[0].Exe);
        var prefix = apps.Where(a => a.Name.StartsWith(t, StringComparison.OrdinalIgnoreCase)).ToList();
        return prefix.Count == 1 ? new WorkspaceAppInfo(prefix[0].Name, prefix[0].Exe) : null;
    }

    private static string? SafeName(string exe) { try { return WindowNative.AppNameOf(exe); } catch { return null; } }

    public WorkspaceUpdateResult? UpdatedFromOpen(Workspace workspace)
    {
        var open = CaptureCandidates() ?? new List<CaptureCandidate>();
        var copy = workspace.Clone();
        var outcome = WorkspaceCapture.Update(copy, open.ToList());
        return new WorkspaceUpdateResult(copy, outcome.Updated, outcome.NotOpen);
    }

    // ---- running

    public WorkspaceRunState? CurrentRun()
    {
        var s = Service;
        if (s == null || !s.IsRunning || s.RunningId == null) return null;
        var step = s.StepNow;
        return new WorkspaceRunState(s.RunningId, s.RunningName ?? "", step?.Step ?? 0, step?.Of ?? 0, step?.Label);
    }

    public Failure? StartRun(Workspace workspace, WorkspaceRunHooks hooks)
    {
        var s = Service;
        if (s == null) return new Failure(ErrorCode.NotRunning, "Perch is not ready yet.");
        var displays = Displays();
        var observer = new WorkspaceService.RunObserver
        {
            ShouldCancel = hooks.ShouldCancel,
            Begin = hooks.Begin,
            Step = hooks.Step,
            Item = (index, r) => hooks.Item(index, Convert(r, displays)),
            End = hooks.End,
            Fail = message => hooks.Fail(new Failure(ErrorCode.Internal, message)),
        };
        var error = s.Start(workspace, observer);
        return error == null ? null : Failure.BusyWith(error);
    }

    /// <summary>What the app's own run reports for one item, as the API's per-item result. A step that found nothing to place is unchanged; one that carries an error code failed.</summary>
    internal static WorkspaceRunItemResult Convert(StepResult r, IReadOnlyList<WorkspaceDisplay> displays)
    {
        var outcome = r.Outcome switch
        {
            StepOutcome.Launched => "launched",
            StepOutcome.Moved => "moved",
            _ => r.ErrorCode != null ? "failed" : r.Reason == WorkspaceReason.NoPlaceSaved ? "unchanged" : "skipped",
        };
        var note = r.Reason == WorkspaceReason.NoPlaceSaved && r.Outcome == StepOutcome.Skipped ? $"{r.Name} has no saved place" : r.Note;
        var displayId = r.DisplayIndex is { } i ? displays.FirstOrDefault(d => d.Info.Index == i)?.Id : null;
        return new WorkspaceRunItemResult(outcome, string.IsNullOrEmpty(note) ? null : note, r.Reason, r.ErrorCode, r.Handle is { } h ? "w" + h : null, displayId, r.Frame);
    }

    public bool CancelCurrentRun()
    {
        var s = Service;
        if (s == null || !s.IsRunning) return false;
        s.RequestCancel();
        return true;
    }
}

/// <summary>The contract's display ids: "d-" plus 12 hex of the SHA-256 of the monitor's device path, in the order <c>NativeDisplays.WorkAreas</c> lists the displays.</summary>
internal static class WorkspaceDisplayIds
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx
    {
        public int Size; public RECT Monitor, Work; public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string String;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfoEx info);
    [DllImport("user32.dll", EntryPoint = "EnumDisplayDevicesW", CharSet = CharSet.Unicode)] private static extern bool EnumDisplayDevices(string? device, uint index, ref DisplayDevice info, uint flags);

    public static string IdFor(string devicePath) => "d-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(devicePath))).ToLowerInvariant()[..12];

    public static List<string> InOrder()
    {
        var found = new List<(int Number, int Order, string Id)>();
        try
        {
            var order = 0;
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
            {
                var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                if (!GetMonitorInfo(monitor, ref info)) return true;
                var device = info.Device ?? "";
                var path = device;
                try
                {
                    var dd = new DisplayDevice { Size = Marshal.SizeOf<DisplayDevice>(), Name = "", String = "", Id = "", Key = "" };
                    if (device.Length > 0 && EnumDisplayDevices(device, 0, ref dd, 0) && !string.IsNullOrWhiteSpace(dd.Id)) path = dd.Id;
                }
                catch (Exception) { }
                found.Add((NativeDisplays.DeviceNumber(device), order++, IdFor(path)));
                return true;
            }, IntPtr.Zero);
        }
        catch (Exception e) { Log.Warn("Could not read the display ids: " + e.Message); }
        return found.OrderBy(f => f.Number == 0 ? int.MaxValue : f.Number).ThenBy(f => f.Order).Select(f => f.Id).ToList();
    }
}
