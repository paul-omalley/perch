using System.Runtime.InteropServices;
using Perch.Core;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Windows.Engine;

/// <summary>Connects the translator to the keyboard hook and keeps its settings in shortcut-translation.json beside the config.</summary>
internal sealed class ShortcutTranslation : IKeyRewriter
{
    private static string File_ => Path.Combine(Paths.DataDir, "shortcut-translation.json");
    private static TranslationSettings settings = Load();
    private readonly ShortcutTranslator translator = new();       // hook thread only
    private readonly Func<string?> frontApp;

    public ShortcutTranslation(Func<string?> frontApp) => this.frontApp = frontApp;

    public static TranslationSettings Settings
    {
        get => settings;
        set
        {
            settings = value;
            try { Directory.CreateDirectory(Paths.DataDir); File.WriteAllText(File_, value.ToJson()); }
            catch (Exception e) { Log.Warn("Could not save the shortcut translation settings: " + e.Message); }
        }
    }

    private static TranslationSettings Load()
    {
        try { return File.Exists(File_) ? TranslationSettings.Parse(File.ReadAllText(File_)) : new(); }
        catch (Exception e) { Log.Warn("Could not read the shortcut translation settings: " + e.Message); return new(); }
    }

    public bool OnKey(ushort vk, bool down)
    {
        // Never inside Perch itself: a shortcut being recorded there must arrive as it was pressed.
        var send = translator.Handle(vk, down, settings, InPerch() ? null : frontApp(), k => (GetAsyncKeyState(k) & 0x8000) != 0);
        if (send == null) return false;
        InputSender.Strokes(send);
        return true;
    }

    private static bool InPerch()
    {
        Win32.GetWindowThreadProcessId(Win32.GetForegroundWindow(), out var pid);
        return pid == (uint)Environment.ProcessId;
    }

    public void Reset() => InputSender.Strokes(translator.Reset());

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int vk);
}
