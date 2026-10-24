using System.Globalization;
using System.Text.RegularExpressions;
using System.Windows.Automation;
using System.Windows.Controls;
using Perch.Core.Devices;

namespace Perch.Platform.Ui;

/// <summary>
/// The typeable number beside a slider, for every slider in the app. The shown text is whatever the row formats ("95%", "1.50 s", "Click or Esc");
/// click it and the plain number opens for typing with its unit as a quiet suffix. What is typed is read, limited to the slider's range and moved
/// to its step by <see cref="NumberEntry"/>, then set on the slider, so the row's own change handler runs exactly once, as it would for a drag.
/// A short orange note beside the field says when the number was limited or rounded.
/// </summary>
public static class TypableSlider
{
    private static readonly Regex UnitAfterNumber = new(@"^[+-]?[\d.,]+\s*(%|[A-Za-z]{1,6})$", RegexOptions.Compiled);

    /// <param name="slider">The slider the number belongs to. Its Minimum, Maximum and tick (step) are the rules for what can be typed.</param>
    /// <param name="title">The row's title, for the field's accessible name.</param>
    /// <param name="format">How the row shows a value.</param>
    /// <param name="step">The slider's step, or 0 for none. A typed number moves to the nearest multiple counted from the minimum.</param>
    /// <param name="width">The field's fixed width.</param>
    /// <param name="unit">The unit to show while typing; worked out from <paramref name="format"/> when null.</param>
    public static EditableNumber Field(Slider slider, string title, Func<double, string> format, double step, double width, string? unit = null)
    {
        AutomationProperties.SetName(slider, title);
        var editor = new EditableNumber(width)
        {
            ShowNoteBeside = true,
            Display = () => format(slider.Value),
            EditText = () => NumberEntry.Format(slider.Value),
            SuffixSource = () => unit ?? UnitOf(format, slider),
            AutomationName = $"{title}, type a value from {NumberEntry.Format(slider.Minimum)} to {NumberEntry.Format(slider.Maximum)}",
        };
        var typing = false;
        slider.ValueChanged += (_, _) =>
        {
            editor.Refresh();
            if (!typing) editor.FlashNote(null);                                   // a drag or an arrow key replaces a note about the last typed number
        };
        editor.Commit = text =>
        {
            if (NumberEntry.Resolve(text, slider.Minimum, slider.Maximum, step) is not { } r) return null;   // not a number: go back quietly
            typing = true;
            try { slider.Value = r.Value; }                                          // the slider's change handler applies it, once
            finally { typing = false; }
            return r.Note;
        };
        return editor;
    }

    /// <summary>The unit in how a value is shown ("s" in "1.5 s", "%" in "95%"), from the current value or either end. Empty if it is not a plain unit.</summary>
    public static string UnitOf(Func<double, string> format, Slider slider)
    {
        foreach (var v in new[] { slider.Value, slider.Maximum, slider.Minimum })
        {
            var m = UnitAfterNumber.Match(format(v).Trim());
            if (m.Success) return m.Groups[1].Value;
        }
        return "";
    }
}
