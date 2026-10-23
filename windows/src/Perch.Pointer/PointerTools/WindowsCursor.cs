using System.ComponentModel;
using System.Runtime.InteropServices;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.PointerTools;

/// <summary>
/// Hides the pointer by swapping the standard system cursors (arrow, I-beam, hand and the rest) for a fully transparent one with SetSystemCursor, and
/// puts them back by asking Windows to reload the user's own cursor scheme (SPI_SETCURSORS), so a custom scheme comes back exactly as it was.
/// Only the standard cursors are covered: a program that draws its own cursor (some games and drawing apps) still shows it.
/// </summary>
internal sealed class WindowsCursorBackend : ICursorBackend
{
    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr CreateCursor(IntPtr instance, int hotX, int hotY, int width, int height, byte[] andPlane, byte[] xorPlane);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetSystemCursor(IntPtr cursor, uint id);
    [DllImport("user32.dll")] private static extern bool DestroyCursor(IntPtr cursor);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SystemParametersInfo(uint action, uint param, IntPtr value, uint flags);

    private const uint SPI_SETCURSORS = 0x0057;

    // OCR_NORMAL, IBEAM, WAIT, CROSS, UP, SIZENWSE, SIZENESW, SIZEWE, SIZENS, SIZEALL, NO, HAND, APPSTARTING, HELP, PIN, PERSON.
    private static readonly uint[] Ids = { 32512, 32513, 32514, 32515, 32516, 32642, 32643, 32644, 32645, 32646, 32648, 32649, 32650, 32651, 32671, 32672 };

    public void HideAll()
    {
        // A 32 x 32 one-bit cursor whose AND mask is all ones and XOR mask all zeros: every pixel keeps what is behind it, so nothing shows.
        var and = new byte[128]; Array.Fill(and, (byte)0xFF);
        var xor = new byte[128];
        var done = 0;
        foreach (var id in Ids)
        {
            var cursor = CreateCursor(IntPtr.Zero, 0, 0, 32, 32, and, xor);
            if (cursor == IntPtr.Zero) continue;
            if (SetSystemCursor(cursor, id)) done++;      // Windows owns the cursor from here on
            else DestroyCursor(cursor);
        }
        if (done == 0) throw new Win32Exception(Marshal.GetLastWin32Error(), "Windows would not let Perch hide the pointer");
    }

    public void RestoreAll()
    {
        if (!SystemParametersInfo(SPI_SETCURSORS, 0, IntPtr.Zero, 0))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Windows would not put the pointer back");
    }
}

/// <summary>The note on disk that says the pointer is hidden.</summary>
internal sealed class FileCursorMarker : ICursorMarker
{
    private static string MarkerPath => System.IO.Path.Combine(Paths.DataDir, "cursor-hidden");
    public bool Exists => File.Exists(MarkerPath);

    public void Write()
    {
        Directory.CreateDirectory(Paths.DataDir);
        File.WriteAllText(MarkerPath, DateTime.Now.ToString("O"));
    }

    public void Clear() { try { if (File.Exists(MarkerPath)) File.Delete(MarkerPath); } catch (Exception e) { Log.Warn("Could not remove the hidden-pointer note: " + e.Message); } }
}
