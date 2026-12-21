using System.Text.Json;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The five pointer choices of the action picker: how they are stored (the Mac's shapes), read back, run and described.</summary>
public class PointerActionsTests
{
    public PointerActionsTests() => PointerKinds.Register();

    [Fact]
    public void AModeChoiceIsStoredWithItsKindAndMode()
    {
        var a = PointerActions.ForMode(PointerActions.Highlighter, ActivationMode.Hold);
        Assert.Equal(ActionKinds.Effects, a.Kind);
        Assert.Equal("hold", a.Mode);
        Assert.Null(a.SpeedFactor);
        Assert.Equal(ActionKinds.ScrollMode, PointerActions.ForMode(PointerActions.ScrollMode, ActivationMode.Toggle).Kind);
        Assert.Equal("toggle", PointerActions.ForMode(PointerActions.ScrollMode, ActivationMode.Toggle).Mode);
    }

    [Fact]
    public void SlowPointerStoresItsOwnSpeedAsAFractionAndClampsIt()
    {
        var a = PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold, 25);
        Assert.Equal(ActionKinds.PointerSpeed, a.Kind);
        Assert.Equal(0.25, a.SpeedFactor);
        Assert.Equal(25, PointerActions.SpeedPercentOf(a));
        Assert.Equal(0.05, PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold, 1).SpeedFactor);
        Assert.Equal(1.0, PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold, 400).SpeedFactor);
        Assert.Null(PointerActions.SpeedPercentOf(PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold)));
    }

    [Fact]
    public void ASpeedIsOnlyKeptForSlowPointer()
    {
        Assert.Null(PointerActions.ForMode(PointerActions.Highlighter, ActivationMode.Hold, 40).SpeedFactor);
    }

    [Fact]
    public void ModeReadsBackAndDefaultsToHold()
    {
        Assert.Equal(ActivationMode.Toggle, PointerActions.ModeOf(PointerActions.ForMode(PointerActions.Highlighter, ActivationMode.Toggle)));
        Assert.Equal(ActivationMode.Hold, PointerActions.ModeOf(new ActionSpec(ActionKinds.Effects)));
    }

    [Theory]
    [InlineData(ActionKinds.Effects, "highlighter")]
    [InlineData(ActionKinds.PointerSpeed, "slowPointer")]
    [InlineData(ActionKinds.ScrollMode, "scrollMode")]
    [InlineData(ActionKinds.Gesture, "gesture")]
    [InlineData(ActionKinds.Press, "press")]
    public void KindsAndChoicesMapBothWays(string kind, string choice)
    {
        Assert.Equal(choice, PointerActions.ChoiceOf(new ActionSpec(kind)));
        Assert.Equal(kind, PointerActions.KindOf(choice));
        Assert.True(PointerActions.IsChoice(choice));
    }

    [Fact]
    public void OtherKindsAreNotPointerChoices()
    {
        Assert.Null(PointerActions.ChoiceOf(new ActionSpec(ActionKinds.Shortcut)));
        Assert.Null(PointerActions.ChoiceOf(null));
        Assert.False(PointerActions.IsChoice("copy"));
    }

    [Fact]
    public void OnlyTheThreeModeChoicesTakeAMode()
    {
        Assert.True(PointerActions.SupportsMode("highlighter"));
        Assert.True(PointerActions.SupportsMode("slowPointer"));
        Assert.True(PointerActions.SupportsMode("scrollMode"));
        Assert.False(PointerActions.SupportsMode("gesture"));
        Assert.False(PointerActions.SupportsMode("press"));
    }

    [Fact]
    public void AGestureOrPressCannotHoldAnotherGestureOrPressOrAMacro()
    {
        Assert.False(PointerActions.AllowedInside("gesture"));
        Assert.False(PointerActions.AllowedInside("press"));
        Assert.False(PointerActions.AllowedInside("macro"));
        Assert.True(PointerActions.AllowedInside("highlighter"));
        Assert.True(PointerActions.AllowedInside("copy"));
    }

    // ---- gesture

    private static GestureSpec SampleGesture() => new()
    {
        Threshold = 140, FreezePointer = false, ShowFeedback = false,
        Actions =
        {
            ["tap"] = new ActionSpec(ActionKinds.MouseClick) { Button = 3 },
            ["up"] = new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" },
            ["down"] = new ActionSpec(ActionKinds.None),
        },
    };

    [Fact]
    public void AGestureRoundTripsAndDropsDoNothingDirections()
    {
        var stored = PointerActions.ForGesture(SampleGesture());
        Assert.Equal(ActionKinds.Gesture, stored.Kind);
        var back = PointerActions.GestureOf(stored);
        Assert.Equal(140, back.Threshold);
        Assert.False(back.FreezePointer);
        Assert.False(back.ShowFeedback);
        Assert.Equal(2, back.Actions.Count);
        Assert.Equal(3, back.TapAction!.Button);
        Assert.Equal("missionControl", back.ActionFor(GestureDirection.Up)!.SystemAction);
        Assert.Null(back.ActionFor(GestureDirection.Down));
    }

    [Fact]
    public void AGestureKeepsTheMacsFieldNamesInTheFile()
    {
        var json = ConfigJson.Serialize(PointerActions.ForGesture(SampleGesture()));
        using var doc = JsonDocument.Parse(json);
        var g = doc.RootElement.GetProperty("gesture");
        Assert.Equal(140, g.GetProperty("threshold").GetDouble());
        Assert.False(g.GetProperty("freezePointer").GetBoolean());
        Assert.False(g.GetProperty("showFeedback").GetBoolean());
        Assert.Equal("missionControl", g.GetProperty("actions").GetProperty("up").GetProperty("systemAction").GetString());
    }

    [Fact]
    public void TheSwipeDistanceStaysInTheMacsRange()
    {
        Assert.Equal(30, PointerActions.GestureOf(PointerActions.ForGesture(new GestureSpec { Threshold = 2 })).Threshold);
        Assert.Equal(400, PointerActions.GestureOf(PointerActions.ForGesture(new GestureSpec { Threshold = 9000 })).Threshold);
    }

    [Fact]
    public void AGestureFromAMacFileWithUnknownFieldsKeepsThem()
    {
        var spec = ConfigJson.Deserialize<ActionSpec>("{\"kind\":\"gesture\",\"gesture\":{\"threshold\":90,\"sequences\":[1,2],\"actions\":{\"up\":{\"kind\":\"shortcut\",\"target\":\"ctrl+t\"}}}}")!;
        var again = PointerActions.ForGesture(PointerActions.GestureOf(spec));
        Assert.Contains("sequences", ConfigJson.Serialize(again));
    }

    [Fact]
    public void AGestureRunsThroughTheFeature()
    {
        var plan = ActionPlanner.Plan(PointerActions.ForGesture(SampleGesture()));
        var feature = Assert.IsType<FeaturePlan>(plan);
        Assert.Equal(PointerKinds.FeatureId, feature.Feature);
        Assert.Equal(ActionKinds.Gesture, feature.Kind);
        Assert.True(ActionPlanner.IsRunnable(PointerActions.ForGesture(SampleGesture())));
    }

    // ---- press

    [Fact]
    public void APressRoundTrips()
    {
        var shortA = new ActionSpec(ActionKinds.MouseClick) { Button = 3 };
        var longA = PointerActions.ForMode(PointerActions.ScrollMode, ActivationMode.Toggle);
        var stored = PointerActions.ForPress(shortA, longA, 0.7);
        Assert.Equal(ActionKinds.Press, stored.Kind);
        var back = PointerActions.PressOf(stored);
        Assert.Equal(0.7, back.LongPressSeconds);
        Assert.Equal(3, back.ShortAction!.Button);
        Assert.Equal(ActionKinds.ScrollMode, back.LongAction!.Kind);
        Assert.Equal(2, PointerActions.ActionCount(stored));
    }

    [Fact]
    public void APressDropsEmptyHalvesAndClampsTheHoldTime()
    {
        var stored = PointerActions.ForPress(null, new ActionSpec(ActionKinds.None), 9);
        var back = PointerActions.PressOf(stored);
        Assert.Empty(back.Actions);
        Assert.Equal(PointerActions.MaxLongPress, back.LongPressSeconds);
        Assert.Equal(PointerActions.MinLongPress, PointerActions.PressOf(PointerActions.ForPress(null, null, 0)).LongPressSeconds);
        Assert.Equal(0, PointerActions.ActionCount(stored));
    }

    [Fact]
    public void APressWithOnlyAFeatureHalfIsRunnable()
    {
        var press = PointerActions.ForPress(null, PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Toggle), 0.45);
        Assert.True(ActionPlanner.IsRunnable(press));
        var plan = Assert.IsType<PressPlan>(ActionPlanner.Plan(press));
        Assert.Null(plan.Short);
        Assert.IsType<FeaturePlan>(plan.Long);
    }

    // ---- words

    [Fact]
    public void SummariesNameTheChoiceAndItsMode()
    {
        Assert.Equal("Highlighter / magnifier · Hold", PointerActions.Summary(PointerActions.ForMode(PointerActions.Highlighter, ActivationMode.Hold)));
        Assert.Equal("Scroll mode · Toggle", PointerActions.Summary(PointerActions.ForMode(PointerActions.ScrollMode, ActivationMode.Toggle)));
        Assert.Equal("Slow pointer · Hold · 20%", PointerActions.Summary(PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold, 20)));
        Assert.Equal("Slow pointer · Hold", PointerActions.Summary(PointerActions.ForMode(PointerActions.SlowPointer, ActivationMode.Hold)));
        Assert.Equal("Gesture (nothing set yet)", PointerActions.Summary(PointerActions.ForGesture(new GestureSpec())));
        Assert.Equal("Gesture · 2 actions", PointerActions.Summary(PointerActions.ForGesture(SampleGesture())));
        Assert.Equal("Short / long press · 1 action", PointerActions.Summary(PointerActions.ForPress(new ActionSpec(ActionKinds.MouseClick) { Button = 3 }, null, 0.45)));
        Assert.Equal("", PointerActions.Summary(new ActionSpec(ActionKinds.Shortcut)));
    }

    [Fact]
    public void EveryChoiceHasAHintAndAGestureKeyTitle()
    {
        foreach (var id in PointerActions.Choices) Assert.False(string.IsNullOrWhiteSpace(PointerActions.Hint(id, ActivationMode.Hold)));
        Assert.NotEqual(PointerActions.Hint("highlighter", ActivationMode.Hold), PointerActions.Hint("highlighter", ActivationMode.Toggle));
        foreach (var key in PointerActions.GestureKeys) Assert.NotEqual(key, PointerActions.GestureKeyTitle(key));
    }

    [Fact]
    public void ThePickerChoicesAreTheCatalogueEntriesWithNoFixedAction()
    {
        foreach (var id in PointerActions.Choices)
        {
            var entry = ActionCatalog.Entry(id);
            Assert.NotNull(entry);
            Assert.Null(entry!.Spec);        // so the picker builds them from their options instead of skipping them
        }
    }

    [Fact]
    public void AMacBindingLoadsAndPlans()
    {
        // As the Mac writes them: effects hold, pointerSpeed with its own factor, scrollMode toggle.
        foreach (var json in new[]
        {
            "{\"kind\":\"effects\",\"mode\":\"hold\"}",
            "{\"kind\":\"pointerSpeed\",\"mode\":\"hold\",\"speedFactor\":0.2}",
            "{\"kind\":\"scrollMode\",\"mode\":\"toggle\"}",
        })
        {
            var a = ConfigJson.Deserialize<ActionSpec>(json)!;
            Assert.NotNull(PointerActions.ChoiceOf(a));
            Assert.IsType<FeaturePlan>(ActionPlanner.Plan(a));
        }
    }

    [Fact]
    public void RegisteringPointerAndLogitechKindsPlansPointerActionsAsRunnable()
    {
        Perch.Logitech.Core.LogitechRegistration.RegisterKinds();
        PointerKinds.Register();
        foreach (var kind in new[] { ActionKinds.ScrollMode, ActionKinds.Effects, ActionKinds.Gesture, ActionKinds.Ring })
        {
            var plan = ActionPlanner.Plan(new ActionSpec(kind));
            Assert.IsNotType<UnavailablePlan>(plan);
            Assert.IsType<FeaturePlan>(plan);
        }
    }
}
