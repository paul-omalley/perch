namespace Perch.Pointer.Core.HyperKey;

public enum HyperKeyEvent
{
    TriggerDown,
    TriggerUp,
    OtherKeyDown,
    OtherKeyUp,
    OtherMouseDown,
    Reset,
}

public enum HyperKeyOutput
{
    ModifiersDown,
    ModifiersUp,
    TapEscape,
    TapCapsLock,
    TapShortcut,
    Swallow,
}

/// <summary>Pure state machine for the Hyper key hold/tap/chord rules.</summary>
public sealed class HyperKeyMachine
{
    public HyperTapAction TapAction { get; set; }
    public bool ShortcutConfigured { get; set; }
    public bool IsHeld { get; private set; }
    /// <summary>True when another keyboard key (not just a mouse click) went down while Hyper was held.</summary>
    public bool KeyboardChordUsed { get; private set; }
    private bool used;

    public HyperKeyMachine(HyperTapAction tapAction = HyperTapAction.Nothing, bool shortcutConfigured = false)
    {
        TapAction = tapAction;
        ShortcutConfigured = shortcutConfigured;
    }

    public IReadOnlyList<HyperKeyOutput> Handle(HyperKeyEvent @event)
    {
        switch (@event)
        {
            case HyperKeyEvent.TriggerDown:
                if (IsHeld) return new[] { HyperKeyOutput.Swallow };
                IsHeld = true;
                used = false;
                KeyboardChordUsed = false;
                return new[] { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersDown };

            case HyperKeyEvent.TriggerUp:
                if (!IsHeld) return new[] { HyperKeyOutput.Swallow };
                IsHeld = false;
                var outputs = new List<HyperKeyOutput> { HyperKeyOutput.Swallow, HyperKeyOutput.ModifiersUp };
                if (!used)
                {
                    switch (TapAction)
                    {
                        case HyperTapAction.Escape: outputs.Add(HyperKeyOutput.TapEscape); break;
                        case HyperTapAction.CapsLock: outputs.Add(HyperKeyOutput.TapCapsLock); break;
                        case HyperTapAction.Shortcut when ShortcutConfigured: outputs.Add(HyperKeyOutput.TapShortcut); break;
                    }
                }
                used = false;
                return outputs;

            case HyperKeyEvent.OtherKeyDown:
                if (IsHeld) { used = true; KeyboardChordUsed = true; }
                return Array.Empty<HyperKeyOutput>();

            case HyperKeyEvent.OtherMouseDown:
                if (IsHeld) used = true;
                return Array.Empty<HyperKeyOutput>();

            case HyperKeyEvent.OtherKeyUp:
                return Array.Empty<HyperKeyOutput>();

            case HyperKeyEvent.Reset:
                if (!IsHeld) return Array.Empty<HyperKeyOutput>();
                IsHeld = false;
                used = false;
                KeyboardChordUsed = false;
                return new[] { HyperKeyOutput.ModifiersUp };

            default:
                return Array.Empty<HyperKeyOutput>();
        }
    }
}
