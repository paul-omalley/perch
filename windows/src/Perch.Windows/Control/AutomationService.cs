using System.IO.Pipes;
using System.Text;
using System.Windows;
using Microsoft.Win32;
using Perch.Platform;
using Perch.Pointer;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Windows.Control.AutomationV2;
using Perch.Windows.Engine;
using Perch.Windows.Shell;

namespace Perch.Windows.Control;

/// <summary>
/// Runs Perch's control server and the perch:// link door while automation is switched on, and stops them when it is switched off. The server
/// listens on this computer only. Links reach a running Perch through a private named pipe (a second launch of Perch.exe --link hands its link over and exits).
/// </summary>
internal sealed class AutomationService : IDisposable
{
    public const string PipeName = "Perch.Windows.Links";

    private readonly WindowsAutomationHost host;
    private readonly FeatureWatcher watcher;
    private System.Threading.Timer? featureTimer;
    private AutomationServer? server;
    private CancellationTokenSource? pipeStop;
    private readonly string dir = Paths.DataDir;

    /// <summary>API v2 for this app run: the jobs, the event bus, the config revision and the router. It outlives the server, so events and jobs survive the switch being turned off and on.</summary>
    public V2Runtime Runtime { get; }

    public AutomationService(PerchEngine engine, Func<IReadOnlyList<Perch.Platform.Features.DeviceInfo>>? devices = null)
    {
        host = new WindowsAutomationHost(engine);
        var bridge = new HostBridge(engine, host);
        if (devices != null) bridge.DeviceSource = devices;
        var modules = AutomationModules.All().ToList();
        foreach (var m in modules.OfType<WorkspacesModule>()) m.Enabled = true;                         // the workspaces area is built: its host part is attached in HostBridge.Workspaces.cs
        Runtime = V2Runtime.Create(bridge, modules, log: LogRequest);
        bridge.Runtime = Runtime;
        watcher = new FeatureWatcher(bridge, Runtime.Events);
        bridge.StartWindowEvents(Runtime.Events);                       // display.changed (windows area)
        Runtime.Services.AfterCommand = () => _ = watcher.PollAsync();
        engine.ConfigChanged += () => { if (!SettingsHostPart.Writing) Runtime.ConfigChanged(); };    // one revision for every config change, whatever caused it (contract section 8.5); a settings write raises its own event, with the keys
        (bridge.Service<IMacrosHost>() as MacrosHostPart)?.Start(Runtime.Services);        // macro.changed for what the Macros page does
        (bridge.Service<IDevicesHost>() as DevicesHostPart)?.Start(Runtime.Services);      // binding.changed, device.changed, device.connected and device.disconnected
        bridge.StartExtras();                                                              // home.changed, sync.changed, backup.created
        AppearanceSettings.AutomationChanged += Apply;
    }

    /// <summary>One line per request in the log: method, route template, status, milliseconds, request id. The Stream Deck asks for the state about once a second, so that and a good /ping are not logged.</summary>
    private static void LogRequest(string line)
    {
        if (line.StartsWith("GET /v1/state 200", StringComparison.Ordinal) || line.StartsWith("GET /v2/state 200", StringComparison.Ordinal) || line.StartsWith("GET /ping 200", StringComparison.Ordinal)) return;
        Log.Info("automation: " + line);
    }

    public int Port => server?.Port ?? 0;
    public string? Token => server?.Token;
    public bool Running => server?.Running == true;

    /// <summary>The perch tool, in the cli folder inside the install folder (never beside Perch.exe: Windows would treat perch.exe and Perch.exe as one file).</summary>
    public static string CliFolder => Path.Combine(AppContext.BaseDirectory.TrimEnd('\\', '/'), "cli");
    public static string CliPath => Path.Combine(CliFolder, "perch.exe");

    /// <summary>Make the server and the links match the switches.</summary>
    public void Apply()
    {
        try
        {
            if (AppearanceSettings.AutomationEnabled)
            {
                if (server == null || !server.Running)
                {
                    server = new AutomationServer(host, dir, Diagnose.Version, "windows", Runtime);
                    if (server.Start()) { Log.Info($"Automation is on (port {server.Port})"); featureTimer ??= new System.Threading.Timer(_ => _ = watcher.PollAsync(), null, 1000, 1000); }
                    else { Log.Warn("Automation could not start: no port was free"); server = null; }
                }
                StartPipe();
            }
            else
            {
                server?.Stop(); server = null;
                featureTimer?.Dispose(); featureTimer = null;
                StopPipe();
                Log.Info("Automation is off");
            }
            if (AppearanceSettings.AutomationEnabled && AppearanceSettings.LinksEnabled) ProtocolRegistration.Register();
            else ProtocolRegistration.Remove();
        }
        catch (Exception e) { Log.Error("Could not apply the automation switches", e); }
    }

    /// <summary>A new token: every tool and Stream Deck button reads automation.json again on its next failure.</summary>
    public string? NewToken() => server?.NewToken();

    /// <summary>Run a perch:// link (from the pipe, or from the command line when Perch started for it). A refused link shows a short notice.</summary>
    public async Task RunLinkAsync(string url)
    {
        var notice = await AutomationLinks.RunAsync(url, AppearanceSettings.AutomationSwitches, host);
        _ = watcher.PollAsync();
        if (notice != null)
        {
            Log.Info("A perch:// link was refused or did not work: " + notice);
            Application.Current?.Dispatcher.BeginInvoke(() => PointerFeature.Flash(notice));
        }
    }

    // ---- the link pipe

    private void StartPipe()
    {
        if (pipeStop != null) return;
        var stop = pipeStop = new CancellationTokenSource();
        _ = Task.Run(async () =>
        {
            while (!stop.IsCancellationRequested)
            {
                try
                {
                    await using var pipe = new NamedPipeServerStream(PipeName, PipeDirection.In, 4, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                    await pipe.WaitForConnectionAsync(stop.Token);
                    using var reader = new StreamReader(pipe, Encoding.UTF8);
                    var line = await reader.ReadLineAsync(stop.Token);
                    if (!string.IsNullOrWhiteSpace(line) && line.Length < 4096) _ = RunLinkAsync(line.Trim());
                }
                catch (OperationCanceledException) { return; }
                catch (Exception e) { Log.Warn("Link pipe: " + e.Message); await Task.Delay(500); }
            }
        });
    }

    private void StopPipe() { pipeStop?.Cancel(); pipeStop = null; }

    /// <summary>Hand a link to the running Perch. False when none is listening.</summary>
    public static bool TryForward(string url)
    {
        try
        {
            using var pipe = new NamedPipeClientStream(".", PipeName, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            pipe.Connect(1500);
            using var writer = new StreamWriter(pipe, new UTF8Encoding(false)) { AutoFlush = true };
            writer.WriteLine(url);
            return true;
        }
        catch (Exception) { return false; }
    }

    public void Dispose()
    {
        AppearanceSettings.AutomationChanged -= Apply;
        StopPipe();
        featureTimer?.Dispose(); featureTimer = null;
        server?.Stop(); server = null;     // removes automation.json
    }
}

/// <summary>The perch:// protocol, registered for the current user only, and the tool's place on the PATH.</summary>
internal static class ProtocolRegistration
{
    private const string Key = @"Software\Classes\perch";

    public static void Register()
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (string.IsNullOrEmpty(exe)) return;
            using var root = Registry.CurrentUser.CreateSubKey(Key);
            root.SetValue("", "URL:Perch Link");
            root.SetValue("URL Protocol", "");
            using var command = root.CreateSubKey(@"shell\open\command");
            var wanted = $"\"{exe}\" --link \"%1\"";
            if ((command.GetValue("") as string) != wanted) command.SetValue("", wanted);
        }
        catch (Exception e) { Log.Warn("Could not register perch:// links: " + e.Message); }
    }

    public static void Remove()
    {
        try { Registry.CurrentUser.DeleteSubKeyTree(Key, throwOnMissingSubKey: false); }
        catch (Exception e) { Log.Warn("Could not remove the perch:// registration: " + e.Message); }
    }

    // ---- PATH

    /// <summary>The folder put on the PATH: the cli folder, which holds perch.exe and nothing else.</summary>
    private static string Dir => AutomationService.CliFolder;

    private static bool IsOurs(string entry)
    {
        var e = entry.Trim().TrimEnd('\\');
        // The cli folder, and the install folder itself (an earlier build put that one on the PATH).
        return string.Equals(e, Dir, StringComparison.OrdinalIgnoreCase) || string.Equals(e, AppContext.BaseDirectory.TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase);
    }

    public static bool OnPath()
    {
        using var env = Registry.CurrentUser.OpenSubKey("Environment");
        var path = env?.GetValue("Path", "", RegistryValueOptions.DoNotExpandEnvironmentNames) as string ?? "";
        return path.Split(';', StringSplitOptions.RemoveEmptyEntries).Any(p => string.Equals(p.Trim().TrimEnd('\\'), Dir, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>Add the cli folder (with perch.exe) to the user's PATH (new terminals see it) and tell Windows the environment changed.</summary>
    public static void AddToPath()
    {
        using var env = Registry.CurrentUser.CreateSubKey("Environment");
        var path = env.GetValue("Path", "", RegistryValueOptions.DoNotExpandEnvironmentNames) as string ?? "";
        if (OnPath()) return;
        env.SetValue("Path", string.IsNullOrEmpty(path) ? Dir : path.TrimEnd(';') + ";" + Dir, RegistryValueKind.ExpandString);
        Broadcast();
    }

    public static void RemoveFromPath()
    {
        try
        {
            using var env = Registry.CurrentUser.OpenSubKey("Environment", writable: true);
            var path = env?.GetValue("Path", "", RegistryValueOptions.DoNotExpandEnvironmentNames) as string;
            if (env == null || path == null) return;
            var kept = path.Split(';', StringSplitOptions.RemoveEmptyEntries).Where(p => !IsOurs(p));
            env.SetValue("Path", string.Join(";", kept), RegistryValueKind.ExpandString);
            Broadcast();
        }
        catch (Exception e) { Log.Warn("Could not take perch off the PATH: " + e.Message); }
    }

    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);

    private static void Broadcast() => SendMessageTimeout((IntPtr)0xFFFF, 0x001A, UIntPtr.Zero, "Environment", 0x0002, 3000, out _);
}
