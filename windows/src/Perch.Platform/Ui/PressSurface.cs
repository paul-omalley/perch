using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Core.Design.Material;

namespace Perch.Platform.Ui;

/// <summary>
/// Material 3 Expressive tappable surface: hover (8%), focus (10%) and pressed (10%) state layers (never stacked),
/// optional corner-radius morph on press (respecting reduced motion), segmented custom corners, and a 3px outer focus ring.
/// </summary>
public class PressSurface : Button
{
    public static readonly DependencyProperty RadiusProperty = DependencyProperty.Register(nameof(Radius), typeof(double), typeof(PressSurface),
        new PropertyMetadata(12.0, (d, _) => ((PressSurface)d).SyncShape(animate: false)));

    private static readonly DependencyProperty AnimatedRadiusProperty = DependencyProperty.Register("AnimatedRadius", typeof(double), typeof(PressSurface),
        new PropertyMetadata(12.0, (d, _) => ((PressSurface)d).ApplyRadius((double)_.NewValue)));

    public double Radius { get => (double)GetValue(RadiusProperty); set => SetValue(RadiusProperty, value); }
    public CornerRadius? CustomCorners { get => customCorners; set { customCorners = value; SyncShape(animate: false); } }
    public double? PressedRadius { get; set; }
    public bool MorphCornerOnPress { get; set; } = true;

    private CornerRadius? customCorners;
    private string? fillKey, edgeKey;
    private string stateLayerKey = PerchTheme.MatHoverOnSurface;
    private string focusRingKey = PerchTheme.MatSecondary;

    public string? FillKey { get => fillKey; set { fillKey = value; ApplyFill(); } }
    public string? EdgeKey { get => edgeKey; set { edgeKey = value; ApplyFill(); } }
    public string StateLayerKey { get => stateLayerKey; set { stateLayerKey = value; ApplyLayerBrushes(); } }
    public string FocusRingKey { get => focusRingKey; set { focusRingKey = value; ApplyLayerBrushes(); } }
    public bool HoverFill { get; set; } = true;
    public bool ScaleOnPress { get; set; } = true;

    private Border? surface, stateLayer, ring, lit;
    private bool isLit, isHovered, isKeyboardFocused;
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
        root.SetValue(Panel.BackgroundProperty, Brushes.Transparent);
        var fill = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Surface" };
        fill.SetValue(Border.BorderThicknessProperty, new Thickness(1));
        var lit = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Lit" };
        lit.SetValue(UIElement.IsHitTestVisibleProperty, false);
        lit.SetValue(UIElement.OpacityProperty, 0.0);
        var state = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Hover" };
        state.SetValue(UIElement.IsHitTestVisibleProperty, false);
        state.SetValue(UIElement.OpacityProperty, 0.0);
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(ContentPresenter.MarginProperty, new TemplateBindingExtension(PaddingProperty));
        content.SetValue(ContentPresenter.HorizontalAlignmentProperty, new TemplateBindingExtension(HorizontalContentAlignmentProperty));
        content.SetValue(ContentPresenter.VerticalAlignmentProperty, new TemplateBindingExtension(VerticalContentAlignmentProperty));
        var ring = new FrameworkElementFactory(typeof(Border)) { Name = "PART_Ring" };
        ring.SetValue(UIElement.IsHitTestVisibleProperty, false);
        ring.SetValue(UIElement.OpacityProperty, 0.0);
        ring.SetValue(Border.BorderThicknessProperty, new Thickness(MaterialStateLayer.FocusRingThickness));
        ring.SetValue(FrameworkElement.MarginProperty, new Thickness(-(MaterialStateLayer.FocusRingThickness + MaterialStateLayer.FocusRingOffset)));
        root.AppendChild(fill);
        root.AppendChild(lit);
        root.AppendChild(state);
        root.AppendChild(content);
        root.AppendChild(ring);
        return new ControlTemplate(typeof(PressSurface)) { VisualTree = root };
    }

    public override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        surface = GetTemplateChild("PART_Surface") as Border;
        stateLayer = GetTemplateChild("PART_Hover") as Border;
        lit = GetTemplateChild("PART_Lit") as Border;
        ring = GetTemplateChild("PART_Ring") as Border;
        if (lit != null) { lit.SetResourceReference(Border.BackgroundProperty, PerchTheme.Accent); lit.Opacity = isLit ? 1 : 0; }
        ApplyLayerBrushes();
        ApplyFill();
        SyncShape(animate: false);
    }

    private void ApplyLayerBrushes()
    {
        if (stateLayer != null) stateLayer.SetResourceReference(Border.BackgroundProperty, isLit ? PerchTheme.OnAccent : stateLayerKey);
        if (ring != null) ring.SetResourceReference(Border.BorderBrushProperty, focusRingKey);
    }

    private void SyncShape(bool animate)
    {
        if (customCorners is { } cc)
        {
            ApplyCorners(cc);
            return;
        }
        var target = IsPressed && MorphCornerOnPress && !PerchMotion.Reduced
            ? (PressedRadius ?? MaterialPressMorph.PressedRadius(Radius))
            : Radius;
        if (!animate || PerchMotion.Reduced)
        {
            BeginAnimation(AnimatedRadiusProperty, null);
            SetValue(AnimatedRadiusProperty, target);
            ApplyRadius(target);
        }
        else
        {
            PerchMotion.To(this, AnimatedRadiusProperty, target, PerchMotion.Morph, PerchMotion.MorphEasing);
        }
    }

    private void ApplyRadius(double r) => ApplyCorners(new CornerRadius(Math.Max(0, r)));

    private void ApplyCorners(CornerRadius corners)
    {
        if (surface != null) surface.CornerRadius = corners;
        if (stateLayer != null) stateLayer.CornerRadius = corners;
        if (lit != null) lit.CornerRadius = corners;
        if (ring != null)
        {
            var pad = MaterialStateLayer.FocusRingThickness + MaterialStateLayer.FocusRingOffset;
            ring.CornerRadius = new CornerRadius(corners.TopLeft + pad, corners.TopRight + pad, corners.BottomRight + pad, corners.BottomLeft + pad);
        }
    }

    private void ApplyFill()
    {
        if (surface == null) return;
        if (fillKey != null) surface.SetResourceReference(Border.BackgroundProperty, fillKey); else surface.ClearValue(Border.BackgroundProperty);
        if (edgeKey != null) surface.SetResourceReference(Border.BorderBrushProperty, edgeKey); else surface.ClearValue(Border.BorderBrushProperty);
        surface.BorderThickness = new Thickness(edgeKey != null ? 1 : 0);
    }

    private void UpdateStateLayer()
    {
        if (stateLayer == null) return;
        var opacity = HoverFill ? MaterialStateLayer.Opacity(isHovered, isKeyboardFocused, IsPressed) : (IsPressed ? MaterialStateLayer.Pressed : 0.0);
        // When using the pre-alpha MatHoverOnSurface brush, scale relative to its 0.08 base; when using solid OnAccent/Primary, use raw opacity.
        var target = stateLayerKey == PerchTheme.MatHoverOnSurface && !isLit
            ? opacity / MaterialStateLayer.Hover
            : opacity;
        PerchMotion.To(stateLayer, OpacityProperty, Math.Clamp(target, 0, 1), PerchMotion.FastEffects);
    }

    public void SetLit(bool on, bool animate = true)
    {
        isLit = on;
        ApplyLayerBrushes();
        if (lit == null) return;
        PerchMotion.To(lit, OpacityProperty, on ? 1 : 0, PerchMotion.State, smooth: animate);
        UpdateStateLayer();
    }

    public bool IsLit => isLit;

    protected override void OnMouseEnter(MouseEventArgs e)
    {
        base.OnMouseEnter(e);
        isHovered = true;
        UpdateStateLayer();
    }

    protected override void OnMouseLeave(MouseEventArgs e)
    {
        base.OnMouseLeave(e);
        isHovered = false;
        UpdateStateLayer();
    }

    protected override void OnIsPressedChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnIsPressedChanged(e);
        UpdateStateLayer();
        SyncShape(animate: true);
    }

    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnGotKeyboardFocus(e);
        isKeyboardFocused = InputManager.Current.MostRecentInputDevice is KeyboardDevice;
        if (ring != null && isKeyboardFocused) ring.Opacity = 1;
        UpdateStateLayer();
    }

    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnLostKeyboardFocus(e);
        isKeyboardFocused = false;
        if (ring != null) ring.Opacity = 0;
        UpdateStateLayer();
    }

    public PressSurface Describe(string name, string? hint = null)
    {
        AutomationProperties.SetName(this, name);
        if (hint != null) AutomationProperties.SetHelpText(this, hint);
        return this;
    }
}
