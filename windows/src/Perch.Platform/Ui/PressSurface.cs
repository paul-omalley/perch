using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Perch.Platform.Ui;

/// <summary>
/// A tappable surface made of custom content (a quick action tile, a hub row, a chip, a device card, a list row that is a button), with the
/// feedback every one of them gets on the Mac (<c>perchPress</c>): on the way down it settles to 97 percent and dims to 70 percent at once, and
/// lets go with the quick ease; a pointer over it adds a faint fill in its own corner shape; keyboard focus draws a 2 pixel accent ring in the same
/// shape (and only keyboard focus: a click does not leave a ring). With animations off in Windows, or a high contrast theme, it only dims.
/// It is a real Button underneath, so Enter, Space, a click, UI Automation's Invoke and the tab order all work.
/// </summary>
public class PressSurface : Button
{
    public static readonly DependencyProperty RadiusProperty = DependencyProperty.Register(nameof(Radius), typeof(double), typeof(PressSurface),
        new PropertyMetadata(12.0, (d, _) => ((PressSurface)d).ApplyShape()));

    /// <summary>The corner radius of the surface, which the hover fill and the focus ring follow.</summary>
    public double Radius { get => (double)GetValue(RadiusProperty); set => SetValue(RadiusProperty, value); }
    private string? fillKey, edgeKey;

    /// <summary>The theme key of the surface's own fill (a card, the accent when it is lit), or null for none. A key, not a brush, so it follows light and dark.</summary>
    public string? FillKey { get => fillKey; set { fillKey = value; ApplyFill(); } }
    /// <summary>The theme key of the hairline edge, or null for none.</summary>
    public string? EdgeKey { get => edgeKey; set { edgeKey = value; ApplyFill(); } }

    /// <summary>Whether the pointer adds a faint fill (a lit tile does not need one).</summary>
    public bool HoverFill { get; set; } = true;
    /// <summary>Whether a press also shrinks it (a hub row, which is wide, only dims).</summary>
    public bool ScaleOnPress { get; set; } = true;

    private Border? surface, hover, ring, lit;
    private bool isLit;
    private readonly ScaleTransform scale = new(1, 1);

    private static ControlTemplate? shared;

    public PressSurface()
    {
        Focusable = true;
        FocusVisualStyle = null;
        Cursor = Cursors.Hand;
        Background = Brushes.Transparent;
        Padding = new Thickness(0);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        RenderTransformOrigin = new Point(0.5, 0.5);
        RenderTransform = scale;
        Template = shared ??= BuildTemplate();
        UseLayoutRounding = false;
    }

    private static ControlTemplate BuildTemplate()
    {
        var root = new FrameworkElementFactory(typeof(Grid));
        root.SetValue(Panel.BackgroundProperty, Brushes.Transparent);          // the whole rectangle takes the press, not only what is painted
        var fill = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Surface" };
        fill.SetValue(Border.BorderThicknessProperty, new Thickness(1));
        var lit = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Lit" };
        lit.SetValue(UIElement.IsHitTestVisibleProperty, false);
        lit.SetValue(UIElement.OpacityProperty, 0.0);
        var hover = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Hover" };
        hover.SetValue(UIElement.IsHitTestVisibleProperty, false);
        hover.SetValue(UIElement.OpacityProperty, 0.0);
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(ContentPresenter.MarginProperty, new TemplateBindingExtension(PaddingProperty));
        content.SetValue(ContentPresenter.HorizontalAlignmentProperty, new TemplateBindingExtension(HorizontalContentAlignmentProperty));
        content.SetValue(ContentPresenter.VerticalAlignmentProperty, new TemplateBindingExtension(VerticalContentAlignmentProperty));
        var ring = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Ring" };
        ring.SetValue(UIElement.IsHitTestVisibleProperty, false);
        ring.SetValue(UIElement.OpacityProperty, 0.0);
        ring.SetValue(Border.BorderThicknessProperty, new Thickness(2));
        root.AppendChild(fill);
        root.AppendChild(lit);
        root.AppendChild(hover);
        root.AppendChild(content);
        root.AppendChild(ring);
        return new ControlTemplate(typeof(PressSurface)) { VisualTree = root };
    }

    public override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        surface = GetTemplateChild("PART_Surface") as Border;
        hover = GetTemplateChild("PART_Hover") as Border;
        lit = GetTemplateChild("PART_Lit") as Border;
        if (lit != null) { lit.SetResourceReference(Border.BackgroundProperty, PerchTheme.Accent); lit.Opacity = isLit ? 1 : 0; }
        ring = GetTemplateChild("PART_Ring") as Border;
        if (hover != null) hover.SetResourceReference(Border.BackgroundProperty, PerchTheme.HoverFill);
        if (ring != null) ring.SetResourceReference(Border.BorderBrushProperty, PerchTheme.Accent);
        ApplyShape();
        ApplyFill();
    }

    private void ApplyShape()
    {
        var corners = new CornerRadius(Radius);
        if (surface != null) surface.CornerRadius = corners;
        if (hover != null) hover.CornerRadius = corners;
        if (lit != null) lit.CornerRadius = corners;
        if (ring != null) ring.CornerRadius = corners;
    }

    private void ApplyFill()
    {
        if (surface == null) return;
        if (fillKey != null) surface.SetResourceReference(Border.BackgroundProperty, fillKey); else { surface.ClearValue(Border.BackgroundProperty); }
        if (edgeKey != null) surface.SetResourceReference(Border.BorderBrushProperty, edgeKey); else { surface.ClearValue(Border.BorderBrushProperty); }
        surface.BorderThickness = new Thickness(edgeKey != null ? 1 : 0);
    }

    /// <summary>
    /// Lights the surface with the accent colour (a quick action that is on), fading it in or out with the state motion. The caller sets the text
    /// colours: white on a lit tile. A lit surface has no hover fill (it would only muddy the colour).
    /// </summary>
    public void SetLit(bool on, bool animate = true)
    {
        isLit = on;
        if (lit == null) return;
        PerchMotion.To(lit, OpacityProperty, on ? 1 : 0, PerchMotion.State, smooth: animate);
    }

    public bool IsLit => isLit;

    // ---- feedback

    protected override void OnMouseEnter(MouseEventArgs e)
    {
        base.OnMouseEnter(e);
        if (HoverFill && hover != null && !isLit) PerchMotion.To(hover, OpacityProperty, 1, PerchMotion.Quick);
    }

    protected override void OnMouseLeave(MouseEventArgs e)
    {
        base.OnMouseLeave(e);
        if (hover != null) PerchMotion.To(hover, OpacityProperty, 0, PerchMotion.Quick);
    }

    protected override void OnIsPressedChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnIsPressedChanged(e);
        var down = IsPressed;
        var shrink = down && ScaleOnPress && !PerchMotion.Reduced ? 0.97 : 1.0;
        if (down)
        {
            // The press answers at once; no animation on the way down.
            scale.BeginAnimation(ScaleTransform.ScaleXProperty, null); scale.BeginAnimation(ScaleTransform.ScaleYProperty, null);
            scale.ScaleX = shrink; scale.ScaleY = shrink;
            BeginAnimation(OpacityProperty, null);
            Opacity = 0.7;
        }
        else
        {
            PerchMotion.To(scale, ScaleTransform.ScaleXProperty, 1, PerchMotion.Quick);
            PerchMotion.To(scale, ScaleTransform.ScaleYProperty, 1, PerchMotion.Quick);
            PerchMotion.To(this, OpacityProperty, 1, PerchMotion.Quick);
        }
    }

    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnGotKeyboardFocus(e);
        // Only the keyboard draws the ring: arriving by a click would leave a ring behind every tile that was pressed.
        if (ring != null && InputManager.Current.MostRecentInputDevice is KeyboardDevice) ring.Opacity = 1;
    }

    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnLostKeyboardFocus(e);
        if (ring != null) ring.Opacity = 0;
    }

    /// <summary>The usual spoken form: a name, and a hint saying what pressing does.</summary>
    public PressSurface Describe(string name, string? hint = null)
    {
        AutomationProperties.SetName(this, name);
        if (hint != null) AutomationProperties.SetHelpText(this, hint);
        return this;
    }
}
