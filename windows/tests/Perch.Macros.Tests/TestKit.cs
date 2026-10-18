using Perch.Core.Config;
using Perch.Macros.Core;

namespace Perch.Macros.Tests;

internal static class T
{
    public const string Id1 = "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11";
    public const string Id2 = "9c1f6f0a-27a1-4a52-8f33-0d2f3b1a7e22";

    public static Macro M(string mode, params MacroStep[] steps) => new()
    {
        Id = Id1, Name = "Test", Mode = mode, Steps = steps.ToList(),
    };

    public static Macro Once(params MacroStep[] steps) => M(MacroModes.Once, steps);

    public static MacroStep Tap(int usage) => MacroStep.Key(usage, KeyActions.Tap);
    public static MacroStep Down(int usage) => MacroStep.Key(usage, KeyActions.Down);
    public static MacroStep Up(int usage) => MacroStep.Key(usage, KeyActions.Up);
    public static MacroStep W(int ms) => MacroStep.Wait(ms);

    public const int A = 0x04, B = 0x05, Shift = 0xE1, Ctrl = 0xE0, Enter = 0x28;

    public static List<MacroOpKind> Kinds(IEnumerable<MacroOp> ops) => ops.Select(o => o.Kind).ToList();

    public static string Describe(IEnumerable<MacroOp> ops) => string.Join(" ", ops.Select(o => o.Kind switch
    {
        MacroOpKind.KeyDown => $"v{o.Usage:X}",
        MacroOpKind.KeyUp => $"^{o.Usage:X}",
        MacroOpKind.MouseDown => $"mv{(int)o.Button}",
        MacroOpKind.MouseUp => $"m^{(int)o.Button}",
        MacroOpKind.Wait => $"w{o.Ms}",
        MacroOpKind.Text => "t",
        MacroOpKind.Wheel => "s",
        _ => "a",
    }));

    public static AppConfig Config(string json) => ConfigStore.Decode(json);
}
