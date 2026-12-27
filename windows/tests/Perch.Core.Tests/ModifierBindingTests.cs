using Perch.Core.Config;
using Xunit;

public class ModifierBindingTests
{
    private static ModifierBinding B(int button, string mods, string action, string? device = null, string? app = null) =>
        new() { Trigger = Trigger.Button(button), Modifiers = mods.Split('+').ToList(), Action = new ActionSpec { Kind = ActionKinds.System, SystemAction = action }, Device = device, App = app };

    [Fact]
    public void NeedsExactlyTheHeldModifiers()
    {
        var all = new[] { B(3, "control+shift", "a") };
        Assert.Single(ModifierBindings.Match(all, null, null, new[] { "shift", "control" }));
        Assert.Empty(ModifierBindings.Match(all, null, null, new[] { "control" }));
        Assert.Empty(ModifierBindings.Match(all, null, null, new[] { "control", "shift", "option" }));
        Assert.Empty(ModifierBindings.Match(all, null, null, Array.Empty<string>()));
    }

    [Fact]
    public void TheNarrowestScopeWins()
    {
        var all = new[] { B(3, "control", "everywhere"), B(3, "control", "device", device: "d"), B(3, "control", "app", app: "a.exe") };
        string Got(string? device, string? app) => ModifierBindings.Match(all, device, app, new[] { "control" }).Single().Action.SystemAction!;
        Assert.Equal("everywhere", Got(null, null));
        Assert.Equal("device", Got("d", "b.exe"));
        Assert.Equal("app", Got("d", "a.exe"));
    }

    [Fact]
    public void AChordNeedsItsHeldButtonAndIsNotAModifierEntry()
    {
        var chord = new ModifierBinding { Trigger = Trigger.Button(4), Hold = Trigger.Button(3), Action = new ActionSpec { Kind = ActionKinds.System, SystemAction = "a" } };
        var all = new[] { chord };
        Assert.Contains(Trigger.Button(3), ModifierBindings.Starters(all, null, null));
        Assert.Empty(ModifierBindings.MatchChords(all, null, null, Array.Empty<Trigger>()));
        Assert.Single(ModifierBindings.MatchChords(all, null, null, new[] { Trigger.Button(3) }));
        Assert.Empty(ModifierBindings.Match(all, null, null, new[] { "control" }));
        var c = new AppConfig();
        ModifierBindings.Write(c, all.ToList());
        Assert.Equal(Trigger.Button(3), ModifierBindings.Read(c).Single().Hold);
    }

    [Fact]
    public void SurvivesASaveAndOverlaysThePlainBindings()
    {
        var c = new AppConfig();
        ModifierBindings.Write(c, new List<ModifierBinding> { B(3, "control", "a") });
        var back = ModifierBindings.Read(c);
        var resolved = ModifierBindings.Overlay(c.Resolve(null, null), ModifierBindings.Match(back, null, null, new[] { "control" }));
        Assert.Equal("a", resolved.ForButton(3)!.Action.SystemAction);
        Assert.Empty(c.Bindings);
    }
}
