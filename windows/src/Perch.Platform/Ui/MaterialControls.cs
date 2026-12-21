using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Platform.Ui;

public enum MaterialButtonStyle { Filled, Tonal, Outlined, Text }
public enum MaterialButtonSize { Small, ExtraSmall }

/// <summary>Material 3 Expressive pill button with corner morph on press and semantic role colours.</summary>
public sealed class MaterialButton : PressSurface
{
    public MaterialButton(string title, Action click, MaterialButtonStyle style = MaterialButtonStyle.Filled,
        MaterialButtonSize size = MaterialButtonSize.Small, SymbolRegular? icon = null, bool destructive = false)
    {
        var height = size == MaterialButtonSize.ExtraSmall ? 32.0 : 40.0;
        Height = height;
        Radius = height / 2.0;
        PressedRadius = 8.0;
        Padding = new Thickness(size == MaterialButtonSize.ExtraSmall ? 12 : 16, 0, size == MaterialButtonSize.ExtraSmall ? 12 : 16, 0);
        HorizontalContentAlignment = HorizontalAlignment.Center;
        VerticalContentAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Left;

        string fgKey;
        switch (style)
        {
            case MaterialButtonStyle.Filled:
                FillKey = destructive ? PerchTheme.MatError : PerchTheme.MatPrimary;
                fgKey = destructive ? PerchTheme.MatOnError : PerchTheme.MatOnPrimary;
                StateLayerKey = fgKey;
                break;
            case MaterialButtonStyle.Tonal:
                FillKey = destructive ? PerchTheme.MatErrorContainer : PerchTheme.MatSecondaryContainer;
                fgKey = destructive ? PerchTheme.MatOnErrorContainer : PerchTheme.MatOnSecondaryContainer;
                StateLayerKey = fgKey;
                break;
            case MaterialButtonStyle.Outlined:
                FillKey = null;
                EdgeKey = destructive ? PerchTheme.MatError : PerchTheme.MatOutline;
                fgKey = destructive ? PerchTheme.MatError : PerchTheme.MatPrimary;
                StateLayerKey = fgKey;
                break;
            default:
                FillKey = null;
                fgKey = destructive ? PerchTheme.MatError : PerchTheme.MatPrimary;
                StateLayerKey = fgKey;
                break;
        }

        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (icon is { } sym)
        {
            var glyph = new SymbolIcon { Symbol = sym, FontSize = 16, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
            glyph.SetResourceReference(Control.ForegroundProperty, fgKey);
            row.Children.Add(glyph);
        }
        var label = new TextBlock { Text = title, FontSize = 14, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
        label.SetResourceReference(TextBlock.ForegroundProperty, fgKey);
        row.Children.Add(label);
        Content = row;
        AutomationProperties.SetName(this, title);
        Click += (_, _) => click();
    }
}

/// <summary>Material 3 Expressive 52x32 switch (scalable to 0.75x for tray panel rows).</summary>
public sealed class MaterialSwitch : PressSurface
{
    private readonly Border track;
    private readonly Border thumb;
    private bool isOn;
    private readonly Action<bool> changed;
    private readonly double scale;

    public bool IsOn => isOn;

    public MaterialSwitch(bool initial, Action<bool> changed, string accessibleName = "Switch", double scale = 1.0)
    {
        isOn = initial;
        this.changed = changed;
        this.scale = scale;
        HoverFill = false;
        MorphCornerOnPress = false;
        Width = 52 * scale;
        Height = 32 * scale;
        Radius = 16 * scale;
        FillKey = null;

        var host = new Grid { Width = Width, Height = Height };
        track = new Border { CornerRadius = new CornerRadius(16 * scale), BorderThickness = new Thickness(2 * scale) };
        thumb = new Border
        {
            CornerRadius = new CornerRadius(12 * scale),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
        };
        host.Children.Add(track);
        host.Children.Add(thumb);
        Content = host;
        AutomationProperties.SetName(this, accessibleName);
        ApplyState(animate: false);
        Click += (_, _) => { SetOn(!isOn); this.changed(isOn); };
    }

    public void SetOn(bool on, bool animate = true)
    {
        isOn = on;
        ApplyState(animate);
    }

    private void ApplyState(bool animate)
    {
        track.SetResourceReference(Border.BackgroundProperty, isOn ? PerchTheme.MatPrimary : PerchTheme.MatSurfaceContainerHighest);
        track.SetResourceReference(Border.BorderBrushProperty, isOn ? PerchTheme.MatPrimary : PerchTheme.MatOutline);
        thumb.SetResourceReference(Border.BackgroundProperty, isOn ? PerchTheme.MatOnPrimary : PerchTheme.MatOutline);
        var diameter = (isOn ? 24.0 : 16.0) * scale;
        var left = (isOn ? 24.0 : 8.0) * scale;
        thumb.Width = diameter;
        thumb.Height = diameter;
        thumb.CornerRadius = new CornerRadius(diameter / 2.0);
        thumb.Margin = new Thickness(left, 0, 0, 0);
        AutomationProperties.SetHelpText(this, isOn ? "On" : "Off");
    }
}

/// <summary>Connected pill button group (e.g. Vivid / Soft palette toggle).</summary>
public sealed class MaterialConnectedGroup<T> : StackPanel
{
    private readonly IReadOnlyList<(T Value, string Title)> items;
    private readonly List<PressSurface> buttons = new();
    private readonly List<TextBlock> labels = new();
    private T selected;
    private readonly Action<T> onSelect;

    public MaterialConnectedGroup(IReadOnlyList<(T Value, string Title)> items, T selected, Action<T> onSelect)
    {
        this.items = items;
        this.selected = selected;
        this.onSelect = onSelect;
        Orientation = Orientation.Horizontal;
        for (var i = 0; i < items.Count; i++)
        {
            var idx = i;
            var left = i == 0 ? 18 : 4;
            var right = i == items.Count - 1 ? 18 : 4;
            var btn = new PressSurface
            {
                Height = 36,
                MinWidth = 76,
                Padding = new Thickness(14, 0, 14, 0),
                CustomCorners = new CornerRadius(left, right, right, left),
                Margin = new Thickness(i == 0 ? 0 : 2, 0, 0, 0),
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
            };
            var lbl = new TextBlock { Text = items[i].Title, FontSize = 14, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
            btn.Content = lbl;
            btn.Describe(items[i].Title);
            btn.Click += (_, _) =>
            {
                this.selected = this.items[idx].Value;
                Paint();
                this.onSelect(this.selected);
            };
            buttons.Add(btn);
            labels.Add(lbl);
            Children.Add(btn);
        }
        Paint();
    }

    private void Paint()
    {
        var cmp = EqualityComparer<T>.Default;
        for (var i = 0; i < items.Count; i++)
        {
            var on = cmp.Equals(items[i].Value, selected);
            buttons[i].FillKey = on ? PerchTheme.MatSecondaryContainer : PerchTheme.MatSurfaceContainerHigh;
            buttons[i].StateLayerKey = on ? PerchTheme.MatOnSecondaryContainer : PerchTheme.MatOnSurface;
            labels[i].SetResourceReference(TextBlock.ForegroundProperty, on ? PerchTheme.MatOnSecondaryContainer : PerchTheme.MatOnSurface);
            labels[i].FontWeight = on ? FontWeights.SemiBold : FontWeights.Medium;
            AutomationProperties.SetItemStatus(buttons[i], on ? "Selected" : "");
        }
    }
}
