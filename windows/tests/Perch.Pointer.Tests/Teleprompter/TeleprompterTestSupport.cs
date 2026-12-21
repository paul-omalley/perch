using Perch.Pointer.Core.Teleprompter;

namespace Perch.Pointer.Tests.Teleprompter;

internal static class T
{
    public static string Fixture(string relative) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", "teleprompter", relative));
    public static byte[] FixtureBytes(string relative) => File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", "teleprompter", relative));

    public static CleanResult Clean(string raw, CleanerOptions? options = null) => ScriptCleaner.Clean(raw, options ?? new CleanerOptions());
    public static List<string> SpokenBlocks(CleanResult r) => r.Blocks.Where(b => b.IsSpoken).Select(b => b.Text).ToList();
    public static string SpokenText(CleanResult r) => string.Join("\n", SpokenBlocks(r));
    public static string AllText(CleanResult r) => string.Join("\n", r.Blocks.Select(b => b.Text));
    public static ScriptBlock S(string t) => ScriptBlock.Spoken(t);
    public static ScriptBlock D(string t) => ScriptBlock.Direction(t);
    public static ScriptBlock H(int level, string t) => ScriptBlock.Heading(level, t);
    public static CleanerOptions Opt(Action<CleanerOptions> change) { var o = new CleanerOptions(); change(o); return o; }
}
