namespace Perch.Platform.Ui;

/// <summary>A short message over the screen, for a button pressed while no Perch window is open. The Pointer feature supplies the drawing.</summary>
public static class ScreenFlash
{
    /// <summary>Call on the UI thread.</summary>
    public static Action<string> Show { get; set; } = text => ToastCenter.Show(text);
}
