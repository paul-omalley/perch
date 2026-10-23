using Microsoft.Win32;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;
using static Perch.Keyboards.KeyboardUi;

namespace Perch.Keyboards;

/// <summary>
/// Getting a VIA keyboard its key layout: from a file the person chooses, or from VIA's public list. Used by the keyboard's own Key layout page and by the
/// "new keyboard found" card on Home, so both do exactly the same thing.
/// </summary>
internal static class DefinitionInstall
{
    /// <summary>What happened, in words, and whether the definition was kept (the keyboard's pages are ready then).</summary>
    internal sealed record Outcome(string Message, StatusTone Tone, bool Saved);

    /// <summary>Ask for a definition file and keep it. Null when the dialog was cancelled.</summary>
    internal static Outcome? ChooseFile(KeyboardsFeature feature, string dataDir, HidInfo info, string title)
    {
        var dialog = new OpenFileDialog { Filter = "VIA definition (*.json)|*.json|All files (*.*)|*.*", Title = "Choose the keyboard's definition" };
        if (dialog.ShowDialog() != true) return null;
        try { return Keep(feature, dataDir, info, title, File.ReadAllBytes(dialog.FileName)); }
        catch (Exception e) { return new Outcome("Could not read that file: " + e.Message, StatusTone.Bad, false); }
    }

    /// <summary>Keep a definition for this keyboard. A file that does not say which keyboard it is for has to be confirmed first.</summary>
    internal static Outcome Keep(KeyboardsFeature feature, string dataDir, HidInfo info, string title, byte[] json)
    {
        try
        {
            var confirmed = false;
            if (DefinitionLocator.IsUnidentified(json))
            {
                // A file that does not say which keyboard it is for cannot be checked, so the person has to say it is the right one.
                if (!Confirm("This definition does not say which keyboard it is for",
                        $"It has no USB ids, so Perch cannot check it belongs to {title} ({info.Id}). Only use it if you are sure it is this keyboard's file; "
                        + "a wrong one would show and write the wrong keys.", "Use it")) return new Outcome("Nothing was saved.", StatusTone.Info, false);
                confirmed = true;
            }
            KeyboardDefinitions.Install(dataDir, json, info.Vid, info.Pid, confirmed);
            feature.DefinitionAdded(info.Vid, info.Pid);
            return new Outcome("Saved. The keyboard's pages are ready.", StatusTone.Good, true);
        }
        catch (InvalidDataException e) { return new Outcome(e.Message, StatusTone.Bad, false); }
        catch (Exception e) { return new Outcome("Could not save the definition: " + e.Message, StatusTone.Bad, false); }
    }

    /// <summary>Look in VIA's public list (and a Keychron's firmware files) and keep what is found. Null when cancelled.</summary>
    internal static async Task<Outcome?> FindAsync(KeyboardsFeature feature, string dataDir, HidInfo info, string title, CancellationToken token)
    {
        try
        {
            var data = await DefinitionFinder.FindAsync(title, info.Manufacturer?.Trim() ?? "", info.Vid, info.Pid, token);
            return Keep(feature, dataDir, info, title, data);
        }
        catch (OperationCanceledException) { return null; }
        catch (DefinitionFinder.NotFound e) { return new Outcome(e.Message, StatusTone.Warning, false); }
        catch (Exception e)
        {
            Log.Warn("Looking up a keyboard definition failed: " + e.Message);
            return new Outcome("Could not look it up (" + e.Message + "). Check the internet connection, or load the file instead.", StatusTone.Bad, false);
        }
    }
}
