namespace Perch.Keyboards.Core;

/// <summary>What is worth telling the person about a particular keyboard, kept out of the pages so it can be tested.</summary>
public static class KeyboardNotes
{
    public const int KeyballVendorId = 0x5957, KeyballProductId = 0x0100;

    public static bool IsKeyball(int vendorId, int productId) => vendorId == KeyballVendorId && productId == KeyballProductId;

    /// <summary>The heading for the keyboard's own keycodes in the picker ("Keyball" for a Keyball, else "This keyboard").</summary>
    public static string CustomGroupTitle(int vendorId, int productId) => IsKeyball(vendorId, productId) ? "Keyball" : "This keyboard";

    /// <summary>A note for the Keys page about how this keyboard is connected, or null.</summary>
    public static string? KeysNote(int vendorId, int productId) => IsKeyball(vendorId, productId)
        ? "The Keyball is split, and VIA only talks to the half that has the USB cable. If the other half is not connected to it, its keys may read as empty or not work here. "
          + "CPI and the scroll divider cannot be set directly: use the Keyball keys (CPI+100, Scrl+ and so on, in the Keyball group when you pick a key) on a key of your own, press them on the keyboard, and then press KBSave to keep the result."
        : null;

    /// <summary>A note for the Macros page when the keyboard has little or no macro memory, or null if it has some.</summary>
    public static string? NoMacrosNote(int macroCount, int macroBufferSize, int vendorId, int productId) =>
        macroCount > 0 && macroBufferSize > 0 ? null
        : IsKeyball(vendorId, productId)
            ? "This Keyball reports no macro memory (Keyball firmware is often built without macros, to leave room on its small chip), so there is nothing to edit here."
            : "This keyboard has no macro memory, so there is nothing to edit here.";
}
