namespace Perch.Core.Config;

public static class ConfigStore
{
    public static string Encode(AppConfig config) => ConfigJson.Serialize(config);

    public static AppConfig Decode(string json) =>
        ConfigJson.Deserialize<AppConfig>(json) ?? throw new InvalidDataException("The config file is empty.");

    /// <summary>Load the file, or write and return the starter config if there is none.</summary>
    public static AppConfig LoadOrCreate(string path)
    {
        if (File.Exists(path)) return Decode(File.ReadAllText(path));
        var starter = AppConfig.Starter();
        Save(starter, path);
        return starter;
    }

    /// <summary>Write the file atomically (a temp file in the same folder, then a replace), keeping one backup.</summary>
    public static void Save(AppConfig config, string path)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(path))!;
        Directory.CreateDirectory(dir);
        var temp = Path.Combine(dir, Path.GetFileName(path) + ".tmp");
        File.WriteAllText(temp, Encode(config));
        if (File.Exists(path)) File.Replace(temp, path, path + ".bak");
        else File.Move(temp, path);
    }
}
