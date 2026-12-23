using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.PointerTools;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Presenting;

/// <summary>
/// A borderless, non-activating, topmost floating countdown pill for Talk Timer. Can be excluded from screen sharing
/// via <c>WDA_EXCLUDEFROMCAPTURE</c> and dragged anywhere on screen; its position snaps back to the chosen corner or centre
/// when the position setting changes or after a stop/restart.
/// </summary>
internal sealed class TalkTimerWindow : Window
{
    private const double MarginDip = 18.0;
    private const double ProgressWidth = 152.0;

    private readonly Border pill;
    private readonly Border accentDot;
    private readonly System.Windows.Controls.TextBlock clockText;
    private readonly System.Windows.Controls.TextBlock stateText;
    private readonly Border progressTrack;
    private readonly Border progressFill;
    private readonly System.Windows.Controls.Button pauseButton;
    private readonly SymbolIcon pauseIcon;
    private readonly System.Windows.Controls.Button plusOneButton;
    private readonly System.Windows.Controls.Button stopButton;

    private TalkTimerSettings settings;
    private TalkTimerStatus status = TalkTimerStatus.Idle;
    private bool userDragged;
    private bool hwndReady;

    public event Action? PauseResumeClicked;
    public event Action? PlusOneClicked;
    public event Action? StopClicked;

    public TalkTimerWindow(TalkTimerSettings initial)
    {
        settings = initial.Normalized();
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowActivated = false;
        ShowInTaskbar = false;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.WidthAndHeight;

        accentDot = new Border
        {
            Width = 8,
            Height = 8,
            CornerRadius = new CornerRadius(4),
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 8, 0),
            Background = new SolidColorBrush(Color.FromRgb(0x64, 0xD2, 0xFF)),
        };

        clockText = new System.Windows.Controls.TextBlock
        {
            Text = "0:00",
            Foreground = Brushes.White,
            FontFamily = new FontFamily("Cascadia Mono, Consolas, Courier New"),
            FontSize = 18,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center,
        };

        stateText = new System.Windows.Controls.TextBlock
        {
            Text = "",
            Foreground = new SolidColorBrush(Color.FromArgb(0xC8, 0xFF, 0xFF, 0xFF)),
            FontSize = 11,
            Margin = new Thickness(8, 2, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Visibility = Visibility.Collapsed,
        };

        pauseIcon = new SymbolIcon(SymbolRegular.Pause24) { FontSize = 13, Foreground = Brushes.White };
        pauseButton = PillIconButton(pauseIcon, "Pause or resume talk timer", () => PauseResumeClicked?.Invoke());
        plusOneButton = PillTextButton("+1m", "Add one minute", () => PlusOneClicked?.Invoke());
        stopButton = PillIconButton(new SymbolIcon(SymbolRegular.Stop24) { FontSize = 13, Foreground = Brushes.White }, "Stop talk timer", () => StopClicked?.Invoke());

        var controls = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(12, 0, 0, 0),
        };
        controls.Children.Add(pauseButton);
        controls.Children.Add(plusOneButton);
        controls.Children.Add(stopButton);

        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            VerticalAlignment = VerticalAlignment.Center,
        };
        row.Children.Add(accentDot);
        row.Children.Add(clockText);
        row.Children.Add(stateText);
        row.Children.Add(controls);

        progressFill = new Border
        {
            Height = 3,
            HorizontalAlignment = HorizontalAlignment.Left,
            CornerRadius = new CornerRadius(1.5),
            Width = 0,
            Background = new SolidColorBrush(Color.FromRgb(0x64, 0xD2, 0xFF)),
        };
        progressTrack = new Border
        {
            Height = 3,
            CornerRadius = new CornerRadius(1.5),
            Background = new SolidColorBrush(Color.FromArgb(0x38, 0xFF, 0xFF, 0xFF)),
            Margin = new Thickness(0, 6, 0, 0),
            Child = progressFill,
            Width = ProgressWidth,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };

        var stack = new StackPanel();
        stack.Children.Add(row);
        stack.Children.Add(progressTrack);

        pill = new Border
        {
            CornerRadius = new CornerRadius(18),
            Padding = new Thickness(14, 8, 10, 8),
            Background = new SolidColorBrush(Color.FromArgb(0xEB, 0x1E, 0x22, 0x2A)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x55, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(1),
            Child = stack,
            Cursor = Cursors.SizeAll,
        };

        Content = pill;
        Opacity = settings.PillOpacity;

        MouseLeftButtonDown += OnPillMouseDown;
        SourceInitialized += (_, _) =>
        {
            hwndReady = true;
            ApplyWindowFlags();
        };
        Loaded += (_, _) =>
        {
            UpdateLayout();
            Place(settings.PillPosition);
        };
    }

    private static System.Windows.Controls.Button PillIconButton(SymbolIcon icon, string tooltip, Action onClick)
    {
        var b = new System.Windows.Controls.Button
        {
            Content = icon,
            Width = 26,
            Height = 24,
            Margin = new Thickness(2, 0, 0, 0),
            Padding = new Thickness(0),
            Background = new SolidColorBrush(Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            ToolTip = tooltip,
        };
        b.Click += (_, e) => { e.Handled = true; onClick(); };
        return b;
    }

    private static System.Windows.Controls.Button PillTextButton(string label, string tooltip, Action onClick)
    {
        var b = new System.Windows.Controls.Button
        {
            Content = new System.Windows.Controls.TextBlock { Text = label, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White },
            Height = 24,
            Margin = new Thickness(3, 0, 2, 0),
            Padding = new Thickness(6, 0, 6, 0),
            Background = new SolidColorBrush(Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            ToolTip = tooltip,
        };
        b.Click += (_, e) => { e.Handled = true; onClick(); };
        return b;
    }

    private void OnPillMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject d && IsInsideButton(d)) return;
        try
        {
            DragMove();
            userDragged = true;
        }
        catch
        {
            // Mouse button released before DragMove started.
        }
    }

    private static bool IsInsideButton(DependencyObject? d)
    {
        while (d != null)
        {
            if (d is System.Windows.Controls.Button) return true;
            d = VisualTreeHelper.GetParent(d);
        }
        return false;
    }

    public void ApplySettings(TalkTimerSettings next, bool positionChanged)
    {
        settings = next.Normalized();
        Opacity = settings.PillOpacity;
        if (hwndReady) ApplyWindowFlags();
        if (positionChanged)
        {
            userDragged = false;
            Place(settings.PillPosition);
        }
        Update(status);
    }

    public void Update(TalkTimerStatus next)
    {
        status = next;
        clockText.Text = next.Phase == TalkTimerPhase.Overtime ? "+" + next.ClockText : next.ClockText;

        if (next.Phase == TalkTimerPhase.Paused)
        {
            stateText.Text = "PAUSED";
            stateText.Visibility = Visibility.Visible;
            pauseIcon.Symbol = SymbolRegular.Play24;
            pauseButton.IsEnabled = true;
        }
        else if (next.Phase == TalkTimerPhase.Overtime)
        {
            stateText.Text = "OVER";
            stateText.Visibility = Visibility.Visible;
            pauseIcon.Symbol = SymbolRegular.Pause24;
            pauseButton.IsEnabled = false;
        }
        else
        {
            stateText.Text = "";
            stateText.Visibility = Visibility.Collapsed;
            pauseIcon.Symbol = SymbolRegular.Pause24;
            pauseButton.IsEnabled = true;
        }

        var (bg, accent) = ColoursFor(next.Urgency);
        pill.Background = new SolidColorBrush(bg);
        accentDot.Background = new SolidColorBrush(accent);
        progressFill.Background = new SolidColorBrush(accent);
        pill.BorderBrush = new SolidColorBrush(Color.FromArgb(0x66, accent.R, accent.G, accent.B));

        var trackW = Math.Max(ProgressWidth, ActualWidth - 28);
        progressTrack.Width = double.IsFinite(trackW) && trackW > 0 ? trackW : ProgressWidth;
        progressFill.Width = Math.Clamp(next.Progress, 0.0, 1.0) * progressTrack.Width;
    }

    private static (Color Background, Color Accent) ColoursFor(TalkTimerUrgency urgency) => urgency switch
    {
        TalkTimerUrgency.Halfway => (Color.FromArgb(0xEB, 0x16, 0x30, 0x3D), Color.FromRgb(0x38, 0xBD, 0xF8)),
        TalkTimerUrgency.Warning => (Color.FromArgb(0xEE, 0x3D, 0x2B, 0x12), Color.FromRgb(0xFB, 0xBF, 0x24)),
        TalkTimerUrgency.Critical => (Color.FromArgb(0xF0, 0x45, 0x1A, 0x1F), Color.FromRgb(0xF8, 0x71, 0x71)),
        TalkTimerUrgency.Overtime => (Color.FromArgb(0xF5, 0x7F, 0x1D, 0x1D), Color.FromRgb(0xFC, 0xA5, 0xA5)),
        _ => (Color.FromArgb(0xEB, 0x1E, 0x22, 0x2A), Color.FromRgb(0x64, 0xD2, 0xFF)),
    };

    public void ResetCustomPosition() => userDragged = false;

    public void EnsureOnScreen()
    {
        if (!userDragged) { Place(settings.PillPosition); return; }
        var work = SystemParameters.WorkArea;
        var w = ActualWidth > 0 ? ActualWidth : 240;
        var h = ActualHeight > 0 ? ActualHeight : 54;
        Left = Math.Clamp(Left, work.Left, Math.Max(work.Left, work.Right - w));
        Top = Math.Clamp(Top, work.Top, Math.Max(work.Top, work.Bottom - h));
    }

    public void Place(TalkTimerPosition position)
    {
        var work = CursorMonitorWorkArea();
        var w = ActualWidth > 0 ? ActualWidth : DesiredSize.Width;
        var h = ActualHeight > 0 ? ActualHeight : DesiredSize.Height;
        if (w <= 0) w = 240;
        if (h <= 0) h = 54;

        Left = position switch
        {
            TalkTimerPosition.TopLeft or TalkTimerPosition.BottomLeft => work.Left + MarginDip,
            TalkTimerPosition.TopRight or TalkTimerPosition.BottomRight => work.Right - w - MarginDip,
            _ => work.Left + (work.Width - w) / 2.0,
        };
        Top = position switch
        {
            TalkTimerPosition.BottomLeft or TalkTimerPosition.BottomCentre or TalkTimerPosition.BottomRight => work.Bottom - h - MarginDip,
            _ => work.Top + MarginDip,
        };
    }

    private static Rect CursorMonitorWorkArea()
    {
        try
        {
            var areas = NativeDisplays.WorkAreas();
            var main = areas.FirstOrDefault(a => a.IsMain) ?? areas.FirstOrDefault();
            if (main != null && main.Scale > 0)
            {
                var (cx, cy) = PointerNative.Cursor();
                var hit = areas.FirstOrDefault(a => cx >= a.Bounds.X && cx < a.Bounds.X + a.Bounds.Width && cy >= a.Bounds.Y && cy < a.Bounds.Y + a.Bounds.Height) ?? main;
                var scale = hit.Scale > 0 ? hit.Scale : 1.0;
                // Convert physical coordinates relative to the primary monitor into WPF DIPs when scales match; otherwise fall back to primary work area.
                if (Math.Abs(scale - main.Scale) < 0.01)
                    return new Rect(hit.Work.X / scale, hit.Work.Y / scale, hit.Work.Width / scale, hit.Work.Height / scale);
            }
        }
        catch { }
        return SystemParameters.WorkArea;
    }

    private void ApplyWindowFlags()
    {
        try
        {
            var hwnd = new WindowInteropHelper(this).EnsureHandle();
            var ex = PresentingNative.GetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE);
            PointerNative.SetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE, ex | PresentingNative.WS_EX_NOACTIVATE | PresentingNative.WS_EX_TOOLWINDOW);
            if (Environment.OSVersion.Version.Build >= 19041)
                PointerNative.SetWindowDisplayAffinity(hwnd, settings.ExcludeFromCapture ? PointerNative.WDA_EXCLUDEFROMCAPTURE : 0u);
        }
        catch (Exception e)
        {
            Log.Warn("talk-timer: could not apply window flags: " + e.Message);
        }
    }
}
