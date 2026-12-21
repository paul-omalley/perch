using Perch.Core.Actions;
using Perch.Pointer.Core;
using Perch.Pointer.Core.HyperKey;
using Xunit;

namespace Perch.Pointer.Tests;

public class HyperKeyTests
{
    [Fact]
    public void HyperSourceEncodesAndCanonicalisesNamedKeys()
    {
        Assert.Equal("capsLock", HyperSource.CapsLock.Encoded);
        Assert.Equal(HyperSource.CapsLock, HyperSource.TryParse("usage:57"));
        Assert.Equal(HyperSource.RightOption, HyperSource.TryParse("rightOption"));
        Assert.Equal(HyperSource.RightCommand, HyperSource.TryParse("usage:231"));
        Assert.Equal("usage:4", HyperSource.TryParse("usage:4")!.Encoded);
        Assert.Null(HyperSource.TryParse("usage:3"));
        Assert.Null(HyperSource.TryParse("unknown"));
    }

    [Fact]
    public void VkAndUsageRoundTripForCommonKeysAndModifiers()
    {
        foreach (var (vk, usage) in new[] { ((ushort)0x14, 0x39), ((ushort)0x41, 0x04), ((ushort)0x5A, 0x1D), ((ushort)0xA3, 0xE4), ((ushort)0xA5, 0xE6), ((ushort)0x5C, 0xE7), ((ushort)0x82, 0x6E) })
        {
            Assert.Equal(usage, HyperKeyMapping.UsageForVk(vk));
            Assert.Equal(vk, HyperKeyMapping.VkForUsage(usage));
        }
        Assert.NotNull(HyperKeyMapping.Warning(HyperSource.ForUsage(0x6E), new HashSet<int>()));
        Assert.NotNull(HyperKeyMapping.Warning(HyperSource.CapsLock, new HashSet<int> { 57 }));
    }

    [Fact]
    public void MachineHandlesHoldRepeatTapChordMouseAndReset()
    {
        var m = new HyperKeyMachine(HyperTapAction.Escape);
        Assert.Equal(new[] { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersDown }, m.Handle(HyperKeyEvent.TriggerDown));
        Assert.Equal(new[] { HyperKeyOutput.Swallow }, m.Handle(HyperKeyEvent.TriggerDown));
        Assert.Equal(new[] { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersUp, HyperKeyOutput.TapEscape }, m.Handle(HyperKeyEvent.TriggerUp));
        Assert.False(m.KeyboardChordUsed);

        // Keyboard chord suppresses tap and marks KeyboardChordUsed.
        m.Handle(HyperKeyEvent.TriggerDown);
        m.Handle(HyperKeyEvent.OtherKeyDown);
        Assert.True(m.KeyboardChordUsed);
        Assert.Equal(new[] { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersUp }, m.Handle(HyperKeyEvent.TriggerUp));

        // Mouse click suppresses tap while keeping KeyboardChordUsed false so mask key VK 0xE8 still fires.
        m.Handle(HyperKeyEvent.TriggerDown);
        m.Handle(HyperKeyEvent.OtherMouseDown);
        Assert.False(m.KeyboardChordUsed);
        Assert.Equal(new[] { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersUp }, m.Handle(HyperKeyEvent.TriggerUp));

        // Reset releases held modifiers.
        m.Handle(HyperKeyEvent.TriggerDown);
        Assert.Equal(new[] { HyperKeyOutput.ModifiersUp }, m.Handle(HyperKeyEvent.Reset));
        Assert.Empty(m.Handle(HyperKeyEvent.Reset));
    }

    [Fact]
    public void EffectiveTapActionOnlyEnablesCapsLockWhenCapsLockIsSource()
    {
        var s = new HyperKeySettings(true, HyperSource.RightOption, HyperTapAction.CapsLock);
        Assert.Equal(HyperTapAction.Nothing, s.EffectiveTapAction);
        Assert.DoesNotContain(HyperTapAction.CapsLock, HyperTapActionExtensions.Offered(HyperSource.RightOption, HyperTapAction.Nothing));
        Assert.Contains(HyperTapAction.CapsLock, HyperTapActionExtensions.Offered(HyperSource.RightOption, HyperTapAction.CapsLock));
    }

    [Fact]
    public void ShortcutModifiersAndFourModifierRoundTrip()
    {
        Assert.Equal(new[] { "control", "option", "shift", "command" }, ShortcutModifiers.Normalised(new[] { "cmd", "alt", "ctrl", "shift", "CTRL" }));
        Assert.True(ShortcutModifiers.IsHyper(new[] { "command", "shift", "option", "control" }));
        Assert.Empty(ShortcutModifiers.TogglingHyper(ShortcutModifiers.Hyper));
        Assert.Equal(ShortcutModifiers.Hyper, ShortcutModifiers.TogglingHyper(new[] { "control" }));

        MacShortcuts.KeyTable = MacKeyMap.WindowsVk;
        var chord = MacShortcuts.ToChordText(17, ShortcutModifiers.Hyper);
        Assert.Equal("ctrl+alt+shift+win+t", chord);
        Assert.Equal("Ctrl + Alt + Shift + Win + T", ChordText.Describe(chord));
        Assert.Equal("Ctrl + Alt + Shift + Win + T", MacKeyMap.Describe(17, ShortcutModifiers.Hyper));
    }
}
