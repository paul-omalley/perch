using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;

namespace Perch.Platform.Ui;

/// <summary>
/// Press and focus feedback for a custom surface that cannot be a <see cref="PressSurface"/> (a key cap or a control pin that already has a transform of its
/// own, or sits in a drawing): it dims to 70 percent at once on the way down and lets go with the quick ease, and keyboard focus draws a 2 pixel accent ring
/// (WPF only shows its focus style for the keyboard, so a click leaves none). Nothing is scaled, so a rotated key stays where it is.
/// </summary>
public static class PressFeedback
{
    private static Style? focusStyle;

    /// <summary>The accent ring, as the focus style of a custom surface.</summary>
    public static Style FocusRing
    {
        get
        {
            if (focusStyle != null) return focusStyle;
            var rect = new FrameworkElementFactory(typeof(Rectangle));
            rect.SetResourceReference(Shape.StrokeProperty, PerchTheme.Accent);
            rect.SetValue(Shape.StrokeThicknessProperty, 2.0);
            rect.SetValue(Rectangle.RadiusXProperty, 6.0);
            rect.SetValue(Rectangle.RadiusYProperty, 6.0);
            rect.SetValue(UIElement.IsHitTestVisibleProperty, false);
            var style = new Style(typeof(Control));
            style.Setters.Add(new Setter(Control.TemplateProperty, new ControlTemplate(typeof(Control)) { VisualTree = rect }));
            style.Seal();
            return focusStyle = style;
        }
    }

    /// <summary>Gives the element press, and keyboard focus feedback. Safe to call once per element.</summary>
    public static T Attach<T>(this T element) where T : FrameworkElement
    {
        element.FocusVisualStyle = FocusRing;
        element.PreviewMouseLeftButtonDown += (_, _) => { element.BeginAnimation(UIElement.OpacityProperty, null); element.Opacity = 0.7; };
        void Release() => PerchMotion.To(element, UIElement.OpacityProperty, 1, PerchMotion.Quick);
        element.PreviewMouseLeftButtonUp += (_, _) => Release();
        element.MouseLeave += (_, _) => { if (element.Opacity < 1) Release(); };
        return element;
    }
}
