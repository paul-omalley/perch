using System.Diagnostics;
using System.Runtime.InteropServices;
using Perch.Core.Config;
using Perch.Devices;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Windows.Elecom;
using Perch.Windows.Engine;
using Perch.Windows.Shell;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// What the API v2 core needs from the running Windows app (contract section 15): the legacy executor (<see cref="WindowsAutomationHost"/>, which puts every call on the UI thread),
/// the three switches, the facts the doctor reports, and the services each area asks for. Area files add their parts in <c>HostBridge.&lt;Area&gt;.cs</c> and register them in
/// <see cref="AutomationHostParts.Attach"/>.
/// </summary>
internal sealed partial class HostBridge : IV2Host
{
    private readonly WindowsAutomationHost inner;
    private readonly PerchEngine engine;
    private readonly Dictionary<Type, object> services = new();

    public HostBridge(PerchEngine engine, WindowsAutomationHost inner)
    {
        this.engine = engine; this.inner = inner;
        AutomationHostParts.Attach(this, engine);
    }

    public string Platform => "windows";
    public string AppVersion => Diagnose.Version;
    public AutomationSwitches Switches => AppearanceSettings.AutomationSwitches;

    public Task<AutomationState> SnapshotAsync() => inner.SnapshotAsync();
    public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) => inner.ExecuteAsync(invocation);

    public void Add<T>(T service) where T : class => services[typeof(T)] = service;
    public T? Service<T>() where T : class => services.TryGetValue(typeof(T), out var s) ? (T)s : null;

    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);

    public PlatformFacts Facts()
    {
        bool? elevated = null, logi = null, assistant = null;
        try { elevated = Diagnose.IsElevatedNow(); } catch (Exception) { }
        try
        {
            var names = Process.GetProcesses().Select(p => { try { return p.ProcessName; } finally { p.Dispose(); } }).ToList();
            logi = Conflicts.Detect(names).OptionsPlus;
        }
        catch (Exception) { }
        try { assistant = ElecomEngine.MouseAssistantRunning(); } catch (Exception) { }
        bool? valid = null; List<string>? problems = null;
        var path = engine.ConfigPath;
        try
        {
            problems = ConfigHealth.Problems(File.Exists(path) ? File.ReadAllText(path) : null);
            valid = problems.Count == 0;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { valid = false; problems = new List<string> { "The config file could not be read: it cannot be opened." }; }
        int? displays = null;
        try { var n = GetSystemMetrics(80); if (n > 0) displays = n; } catch (Exception) { }
        return new PlatformFacts
        {
            Elevated = elevated, LogiOptionsRunning = logi, MouseAssistantRunning = assistant, ConfigPath = path, ConfigValid = valid, ConfigProblem = problems?.FirstOrDefault(), ConfigProblems = problems,
            DisplayCount = displays, Os = "Windows " + Environment.OSVersion.Version,
            Permissions = new Dictionary<string, string> { ["accessibility"] = "not-applicable", ["inputMonitoring"] = "not-applicable", ["screenRecording"] = "not-applicable" },
        };
    }
}
