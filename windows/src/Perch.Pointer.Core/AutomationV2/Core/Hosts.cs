using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>Facts about this computer the diagnostics areas report on. The platform host fills what it knows; null means "could not tell".</summary>
public sealed record PlatformFacts
{
    public bool? Elevated { get; init; }
    public bool? LogiOptionsRunning { get; init; }
    public bool? MouseAssistantRunning { get; init; }
    public string? ConfigPath { get; init; }
    public bool? ConfigValid { get; init; }
    public string? ConfigProblem { get; init; }
    /// <summary>Every problem found in the config file (<c>ConfigHealth</c>); <see cref="ConfigProblem"/> is the first.</summary>
    public IReadOnlyList<string>? ConfigProblems { get; init; }
    public int? DisplayCount { get; init; }
    public int? ConnectedDevices { get; init; }
    public string? Os { get; init; }
    /// <summary>OS permission states by name (granted, denied, unknown or not-applicable) for <c>/v2/capabilities</c>.</summary>
    public IReadOnlyDictionary<string, string>? Permissions { get; init; }
}

/// <summary>
/// What the API core needs from the app (contract section 15.1): the legacy executor, a hop to the UI thread, the switches, who and where we are.
/// Area modules ask for their own narrow interface through <see cref="Service{T}"/> (the platform host registers it), so the core never edits
/// when an area is added.
/// </summary>
public interface IV2Host : IAutomationHost
{
    string Platform { get; }
    string AppVersion { get; }
    AutomationSwitches Switches { get; }
    PlatformFacts Facts();
    /// <summary>The service of this type the host provides for an area, or null.</summary>
    T? Service<T>() where T : class;
}

/// <summary>A host built from an <see cref="IAutomationHost"/> alone: what the server tests and the pure router use when no platform host is given.</summary>
public sealed class BasicHost : IV2Host
{
    private readonly IAutomationHost inner;
    private readonly Dictionary<Type, object> services = new();
    public BasicHost(IAutomationHost inner, string version, string platform = "windows", AutomationSwitches? switches = null)
    {
        this.inner = inner; AppVersion = version; Platform = platform; Switches = switches ?? new AutomationSwitches();
    }
    public string Platform { get; }
    public string AppVersion { get; }
    public AutomationSwitches Switches { get; set; }
    public PlatformFacts FactsValue { get; set; } = new();
    public PlatformFacts Facts() => FactsValue;
    public Task<AutomationState> SnapshotAsync() => inner.SnapshotAsync();
    public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) => inner.ExecuteAsync(invocation);
    public BasicHost With<T>(T service) where T : class { services[typeof(T)] = service; return this; }
    public T? Service<T>() where T : class => services.TryGetValue(typeof(T), out var s) ? (T)s : null;
}
