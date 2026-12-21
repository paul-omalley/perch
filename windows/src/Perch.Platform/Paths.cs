namespace Perch.Platform;

public static class Paths
{
    public static string DataDir
    {
        get
        {
            var custom = Environment.GetEnvironmentVariable("PERCH_REGISTRY_DIR");
            if (!string.IsNullOrEmpty(custom)) return custom;
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Perch");
        }
    }
    public static string ConfigFile => Path.Combine(DataDir, "config.json");
    public static string LogDir => Path.Combine(DataDir, "logs");
    public static string LogFile => Path.Combine(LogDir, "perch.log");

    /// <summary>ELECOM's library, loaded from the Mouse Assistant install (never copied or bundled).</summary>
    public static string ElecomAgentDll => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "ELECOM", "MouseAssistant", "ElecomAgentService.dll");
}
