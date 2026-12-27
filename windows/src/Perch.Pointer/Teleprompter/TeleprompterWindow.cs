using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Teleprompter;
using Perch.Pointer.Overlay;
using Perch.Pointer.Presenting;
using Perch.Pointer.WindowTools;

namespace Perch.Pointer.Teleprompter;

internal abstract record TeleprompterUiAction
{
    public sealed record PlayPause : TeleprompterUiAction;
    public sealed record Slower : TeleprompterUiAction;
    public sealed record Faster : TeleprompterUiAction;
    public sealed record Close : TeleprompterUiAction;
    public sealed record SetMode(TeleprompterMode Mode) : TeleprompterUiAction;
    public sealed record JumpSection(int Index) : TeleprompterUiAction;
    public sealed record Nudge(double Words) : TeleprompterUiAction;
    public sealed record Top : TeleprompterUiAction;
    public sealed record End : TeleprompterUiAction;
    public sealed record Paste : TeleprompterUiAction;
    public sealed record ImportFile(string Path) : TeleprompterUiAction;
    public sealed record LoadText(string Text) : TeleprompterUiAction;
}

internal readonly record struct TeleprompterDisplayState(
    double Position,
    bool IsRunning,
    TeleprompterMode Mode,
    int Wpm,
    int? Countdown,
    TeleprompterProgress Progress,
    bool HasWords,
    bool Loading,
    string? ScriptTitle);

/// <summary>
/// Borderless topmost non-activating teleprompter overlay window with WDA_EXCLUDEFROMCAPTURE support,
/// click-through (WS_EX_TRANSPARENT), horizontal mirror transform, reading guide band, 3-2-1 countdown,
/// snap-to-top, and per-display remembered frame.
/// </summary>
internal sealed class TeleprompterWindow : Window
{
    private const double GuideBandFraction = 0.34;
    private readonly string framesFile;
    private readonly Border rootBorder;
    private readonly Grid chromeBar;
    private readonly TextBlock titleText;
    private readonly TextBlock statusBadge;
    private readonly TextBlock wpmText;
    private readonly TextBlock clockText;
    private readonly Button playButton;
    private readonly Button sectionsButton;
    private readonly Button manualBtn, paceBtn, voiceBtn;
    private readonly Border guideBand;
    private readonly ScrollViewer scroller;
    private readonly Grid scriptHost;
    private readonly StackPanel scriptPanel;
    private readonly TextBlock emptyText;
    private readonly Border countdownOverlay;
    private readonly TextBlock countdownText;
    private readonly Border toastBorder;
    private readonly TextBlock toastText;
    private readonly ScaleTransform mirrorTransform = new(1, 1);
    private readonly DispatcherTimer toastTimer;

    private TeleprompterSettings settings = new();
    private IReadOnlyList<ScriptBlock> currentBlocks = Array.Empty<ScriptBlock>();
    private IReadOnlyList<ScriptNavigation.Section> currentSections = Array.Empty<ScriptNavigation.Section>();
    private ScrollLineMap lineMap = ScrollLineMap.Empty;
    private readonly List<(TextBlock Block, int StartWord, int WordCount)> blockLayout = new();
    private IntPtr hwnd;
    private bool snapToTop;
    private bool suppressScrollSave;
    private double lastPosition;

    public Action<TeleprompterUiAction>? OnAction { get; set; }
    public IntPtr Handle => hwnd;

    public TeleprompterWindow(string framesFile)
    {
        this.framesFile = framesFile;
        Title = "Perch Teleprompter";
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        ResizeMode = ResizeMode.CanResizeWithGrip;
        MinWidth = TeleprompterPlacement.MinimumSize.Width;
        MinHeight = TeleprompterPlacement.MinimumSize.Height;
        Width = TeleprompterPlacement.DefaultSize.Width;
        Height = TeleprompterPlacement.DefaultSize.Height;
        AllowDrop = true;
        Focusable = true;

        toastTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.8) };
        toastTimer.Tick += (_, _) => { toastTimer.Stop(); toastBorder.Visibility = Visibility.Collapsed; };

        var outer = new Grid();
        rootBorder = new Border
        {
            CornerRadius = new CornerRadius(14),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(60, 255, 255, 255)),
            Background = Brushes.Black,
            ClipToBounds = true,
        };
        outer.Children.Add(rootBorder);

        var contentGrid = new Grid();
        contentGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        contentGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        contentGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        rootBorder.Child = contentGrid;

        // Top chrome bar (drag handle + controls)
        chromeBar = new Grid
        {
            Background = new SolidColorBrush(Color.FromArgb(110, 20, 20, 20)),
            Margin = new Thickness(0),
        };
        chromeBar.MouseLeftButtonDown += OnHeaderDrag;
        var barDock = new DockPanel { Margin = new Thickness(10, 6, 8, 6), LastChildFill = true };

        var rightControls = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        DockPanel.SetDock(rightControls, Dock.Right);

        manualBtn = ChipButton("Manual", () => OnAction?.Invoke(new TeleprompterUiAction.SetMode(TeleprompterMode.Manual)));
        paceBtn = ChipButton("Pace", () => OnAction?.Invoke(new TeleprompterUiAction.SetMode(TeleprompterMode.Pace)));
        voiceBtn = ChipButton("Voice", () => OnAction?.Invoke(new TeleprompterUiAction.SetMode(TeleprompterMode.Voice)));
        var slowerBtn = SmallButton("-", () => OnAction?.Invoke(new TeleprompterUiAction.Slower()));
        wpmText = new TextBlock { Text = "150", Foreground = Brushes.White, FontSize = 12, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 4, 0) };
        var fasterBtn = SmallButton("+", () => OnAction?.Invoke(new TeleprompterUiAction.Faster()));
        playButton = ChipButton("Play", () => OnAction?.Invoke(new TeleprompterUiAction.PlayPause()));
        sectionsButton = ChipButton("Sections", ShowSectionsMenu);
        var closeBtn = SmallButton("X", () => OnAction?.Invoke(new TeleprompterUiAction.Close()));

        rightControls.Children.Add(manualBtn);
        rightControls.Children.Add(paceBtn);
        rightControls.Children.Add(voiceBtn);
        rightControls.Children.Add(slowerBtn);
        rightControls.Children.Add(wpmText);
        rightControls.Children.Add(fasterBtn);
        rightControls.Children.Add(playButton);
        rightControls.Children.Add(sectionsButton);
        rightControls.Children.Add(closeBtn);
        barDock.Children.Add(rightControls);

        var leftInfo = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        titleText = new TextBlock
        {
            Text = "Teleprompter",
            Foreground = Brushes.White,
            FontSize = 12,
            FontWeight = FontWeights.SemiBold,
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxWidth = 220,
            VerticalAlignment = VerticalAlignment.Center,
        };
        statusBadge = new TextBlock
        {
            Text = "",
            Foreground = new SolidColorBrush(Color.FromRgb(180, 220, 255)),
            FontSize = 11,
            Margin = new Thickness(8, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
        };
        leftInfo.Children.Add(titleText);
        leftInfo.Children.Add(statusBadge);
        barDock.Children.Add(leftInfo);
        chromeBar.Children.Add(barDock);
        Grid.SetRow(chromeBar, 0);
        contentGrid.Children.Add(chromeBar);

        // Script area
        var bodyGrid = new Grid { ClipToBounds = true };
        Grid.SetRow(bodyGrid, 1);
        contentGrid.Children.Add(bodyGrid);

        guideBand = new Border
        {
            Height = 76,
            VerticalAlignment = VerticalAlignment.Top,
            IsHitTestVisible = false,
            Background = new SolidColorBrush(Color.FromArgb(40, 255, 255, 255)),
            BorderThickness = new Thickness(0, 1, 0, 1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(70, 255, 255, 255)),
        };
        bodyGrid.Children.Add(guideBand);

        scriptHost = new Grid { RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = mirrorTransform };
        scroller = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            CanContentScroll = false,
            Background = Brushes.Transparent,
            Focusable = false,
        };
        scroller.PreviewMouseWheel += OnScriptWheel;
        scroller.PreviewMouseLeftButtonDown += (_, _) => Focus();

        scriptPanel = new StackPanel { Orientation = Orientation.Vertical };
        scroller.Content = scriptPanel;
        scriptHost.Children.Add(scroller);
        bodyGrid.Children.Add(scriptHost);

        emptyText = new TextBlock
        {
            Text = "Nothing to read",
            Foreground = new SolidColorBrush(Color.FromArgb(180, 255, 255, 255)),
            FontSize = 18,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            TextAlignment = TextAlignment.Center,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(24),
        };
        bodyGrid.Children.Add(emptyText);

        countdownOverlay = new Border
        {
            Visibility = Visibility.Collapsed,
            Background = new SolidColorBrush(Color.FromArgb(140, 0, 0, 0)),
            IsHitTestVisible = false,
        };
        countdownText = new TextBlock
        {
            Text = "3",
            FontSize = 96,
            FontWeight = FontWeights.Bold,
            Foreground = Brushes.White,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        countdownOverlay.Child = countdownText;
        bodyGrid.Children.Add(countdownOverlay);

        toastBorder = new Border
        {
            Visibility = Visibility.Collapsed,
            CornerRadius = new CornerRadius(10),
            Background = new SolidColorBrush(Color.FromArgb(200, 30, 30, 30)),
            Padding = new Thickness(12, 6, 12, 6),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 0, 14),
            IsHitTestVisible = false,
        };
        toastText = new TextBlock { Foreground = Brushes.White, FontSize = 13, FontWeight = FontWeights.Medium };
        toastBorder.Child = toastText;
        bodyGrid.Children.Add(toastBorder);

        // Footer progress bar
        clockText = new TextBlock
        {
            Text = "0:00 / 0:00",
            Foreground = new SolidColorBrush(Color.FromArgb(170, 255, 255, 255)),
            FontSize = 11,
            Margin = new Thickness(12, 3, 12, 5),
            HorizontalAlignment = HorizontalAlignment.Right,
        };
        Grid.SetRow(clockText, 2);
        contentGrid.Children.Add(clockText);

        Content = outer;

        SourceInitialized += (_, _) =>
        {
            hwnd = new WindowInteropHelper(this).Handle;
            ApplyWindowStyles();
        };
        SizeChanged += (_, _) => { UpdateGuidePosition(); RebuildLineMap(); ScrollTo(lastPosition); RememberFrame(); };
        LocationChanged += (_, _) => RememberFrame();
        KeyDown += OnKeyPressed;
        DragOver += (_, e) =>
        {
            e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) || e.Data.GetDataPresent(DataFormats.Text)
                ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        };
        Drop += OnDropped;
    }

    public void ApplySettings(TeleprompterSettings newSettings)
    {
        var snapTurnedOn = newSettings.SnapToTop && !snapToTop;
        settings = newSettings.Clamped();
        snapToTop = settings.SnapToTop;

        rootBorder.Background = new SolidColorBrush(ToColor(settings.BackgroundColor));
        Opacity = settings.Opacity;
        mirrorTransform.ScaleX = settings.Mirror ? -1 : 1;
        guideBand.Visibility = settings.GuideBand ? Visibility.Visible : Visibility.Collapsed;
        wpmText.Text = settings.Wpm.ToString();

        ApplyWindowStyles();
        RenderBlocks();
        if (snapTurnedOn && IsVisible) SnapIfNeeded();
    }

    public void SetScript(IReadOnlyList<ScriptBlock> blocks, IReadOnlyList<ScriptNavigation.Section> sections)
    {
        currentBlocks = blocks;
        currentSections = sections;
        sectionsButton.Visibility = sections.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        RenderBlocks();
    }

    public void UpdateDisplay(TeleprompterDisplayState d)
    {
        lastPosition = d.Position;
        titleText.Text = string.IsNullOrWhiteSpace(d.ScriptTitle) ? "Teleprompter" : d.ScriptTitle;
        statusBadge.Text = d.Loading ? "Loading…" : (d.IsRunning ? $"Running · {d.Mode.Title()}" : d.Mode.Title());
        playButton.Content = d.IsRunning ? "Pause" : "Play";
        wpmText.Text = d.Wpm.ToString();
        clockText.Text = d.HasWords
            ? $"{TeleprompterProgress.Clock(d.Progress.Elapsed)} / {TeleprompterProgress.Clock(d.Progress.Elapsed + d.Progress.Remaining)}"
            : "0:00";

        UpdateModeChip(manualBtn, d.Mode == TeleprompterMode.Manual);
        UpdateModeChip(paceBtn, d.Mode == TeleprompterMode.Pace);
        UpdateModeChip(voiceBtn, d.Mode == TeleprompterMode.Voice);

        if (d.Loading)
        {
            emptyText.Text = "Loading…";
            emptyText.Visibility = Visibility.Visible;
        }
        else if (!d.HasWords)
        {
            emptyText.Text = "Nothing to read";
            emptyText.Visibility = Visibility.Visible;
        }
        else
        {
            emptyText.Visibility = Visibility.Collapsed;
        }

        if (d.Countdown is { } c)
        {
            countdownText.Text = c.ToString();
            countdownOverlay.Visibility = Visibility.Visible;
        }
        else
        {
            countdownOverlay.Visibility = Visibility.Collapsed;
        }

        ScrollTo(d.Position);
    }

    public void ShowToast(string message)
    {
        toastText.Text = message;
        toastBorder.Visibility = Visibility.Visible;
        toastTimer.Stop();
        toastTimer.Start();
    }

    public void PresentOnPointerMonitor()
    {
        var monitors = OverlayWindow.Monitors();
        if (monitors.Count == 0) return;
        var (px, py) = PointerNative.Cursor();
        var mon = monitors.FirstOrDefault(m => px >= m.X && px < m.X + m.Width && py >= m.Y && py < m.Y + m.Height);
        if (mon.Width <= 0) mon = monitors.FirstOrDefault(m => m.Primary);
        if (mon.Width <= 0) mon = monitors[0];

        var visible = new PrompterRect(mon.X / mon.Scale, mon.Y / mon.Scale, mon.Width / mon.Scale, mon.Height / mon.Scale);
        var saved = LoadSavedFrame(MonitorKey(mon));
        var target = TeleprompterPlacement.Restore(saved, visible, snapToTop);
        suppressScrollSave = true;
        Left = target.X;
        Top = target.Y;
        Width = target.Width;
        Height = target.Height;
        suppressScrollSave = false;
        Show();
        ApplyWindowStyles();
        UpdateGuidePosition();
        RebuildLineMap();
        ScrollTo(lastPosition);
        RememberFrame();
    }

    public void EnsureOnScreen()
    {
        if (!IsVisible) return;
        var monitors = OverlayWindow.Monitors();
        if (monitors.Count == 0) return;
        var visibles = monitors.Select(m => new PrompterRect(m.X / m.Scale, m.Y / m.Scale, m.Width / m.Scale, m.Height / m.Scale)).ToList();
        var current = new PrompterRect(Left, Top, Width, Height);
        var idx = TeleprompterPlacement.BestDisplay(current, visibles);
        PrompterRect target;
        if (idx is { } i)
        {
            target = snapToTop
                ? TeleprompterPlacement.TopCentre(new PrompterSize(Width, Height), visibles[i])
                : TeleprompterPlacement.Clamp(current, visibles[i]);
        }
        else
        {
            target = TeleprompterPlacement.DefaultFrame(visibles[0], snapToTop);
        }
        suppressScrollSave = true;
        Left = target.X;
        Top = target.Y;
        Width = target.Width;
        Height = target.Height;
        suppressScrollSave = false;
    }

    public void SnapIfNeeded()
    {
        if (!snapToTop || !IsVisible) return;
        var monitors = OverlayWindow.Monitors();
        if (monitors.Count == 0) return;
        var visibles = monitors.Select(m => new PrompterRect(m.X / m.Scale, m.Y / m.Scale, m.Width / m.Scale, m.Height / m.Scale)).ToList();
        var current = new PrompterRect(Left, Top, Width, Height);
        var idx = TeleprompterPlacement.BestDisplay(current, visibles) ?? 0;
        var target = TeleprompterPlacement.TopCentre(new PrompterSize(Width, Height), visibles[idx]);
        suppressScrollSave = true;
        Left = target.X;
        Top = target.Y;
        Width = target.Width;
        Height = target.Height;
        suppressScrollSave = false;
    }

    private void ApplyWindowStyles()
    {
        if (hwnd == IntPtr.Zero) return;
        try
        {
            var ex = PointerNative.GetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE);
            ex |= PresentingNative.WS_EX_NOACTIVATE | PresentingNative.WS_EX_TOOLWINDOW;
            if (settings.ClickThrough) ex |= (int)WindowNative.WS_EX_TRANSPARENT;
            else ex &= ~(int)WindowNative.WS_EX_TRANSPARENT;
            PointerNative.SetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE, ex);

            if (Environment.OSVersion.Version.Build >= 19041)
                PointerNative.SetWindowDisplayAffinity(hwnd, settings.ExcludeFromCapture ? PointerNative.WDA_EXCLUDEFROMCAPTURE : 0u);
        }
        catch (Exception e)
        {
            Log.Warn("teleprompter: could not apply window flags: " + e.Message);
        }
    }

    private void RenderBlocks()
    {
        scriptPanel.Children.Clear();
        blockLayout.Clear();
        var pad = settings.SideMargin;
        var topSpacer = Math.Max(40, ActualHeight * GuideBandFraction);
        var bottomSpacer = Math.Max(120, ActualHeight * 0.7);
        scriptPanel.Margin = new Thickness(pad, topSpacer, pad, bottomSpacer);

        var textBrush = new SolidColorBrush(ToColor(settings.TextColor));
        var headingColor = ToColor(settings.TextColor);
        var headingBrush = new SolidColorBrush(Color.FromArgb(215, headingColor.R, headingColor.G, headingColor.B));
        var dirBrush = new SolidColorBrush(Color.FromArgb(145, headingColor.R, headingColor.G, headingColor.B));
        var wordCursor = 0;
        var lineHeight = settings.FontSize * settings.LineSpacing;

        foreach (var block in currentBlocks)
        {
            switch (block)
            {
                case ScriptBlock.Heading h:
                    scriptPanel.Children.Add(new TextBlock
                    {
                        Text = h.Text,
                        Foreground = headingBrush,
                        FontSize = Math.Max(18, settings.FontSize * 0.72),
                        FontWeight = FontWeights.SemiBold,
                        TextWrapping = TextWrapping.Wrap,
                        Margin = new Thickness(0, settings.FontSize * 0.4, 0, settings.FontSize * 0.2),
                    });
                    break;
                case ScriptBlock.Direction d when Cues.Kind(d.Text) is { } cue:
                    scriptPanel.Children.Add(Badge(cue, d.Text));
                    break;
                case ScriptBlock.Direction d:
                    scriptPanel.Children.Add(new TextBlock
                    {
                        Text = "[" + d.Text + "]",
                        Foreground = dirBrush,
                        FontSize = Math.Max(16, settings.FontSize * 0.65),
                        FontStyle = FontStyles.Italic,
                        TextWrapping = TextWrapping.Wrap,
                        Margin = new Thickness(0, 4, 0, settings.FontSize * 0.2),
                    });
                    break;
                case ScriptBlock.Spoken s:
                {
                    var count = ScriptStats.CountWords(s.Text);
                    var tb = new TextBlock
                    {
                        Text = s.Text,
                        Foreground = textBrush,
                        FontSize = settings.FontSize,
                        LineHeight = lineHeight,
                        LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
                        TextWrapping = TextWrapping.Wrap,
                        Margin = new Thickness(0, 0, 0, settings.FontSize * 0.45),
                    };
                    scriptPanel.Children.Add(tb);
                    if (count > 0) blockLayout.Add((tb, wordCursor, count));
                    wordCursor += count;
                    break;
                }
            }
        }
        Dispatcher.BeginInvoke(DispatcherPriority.Loaded, () => { RebuildLineMap(); ScrollTo(lastPosition); });
    }

    private FrameworkElement Badge(CueKind cue, string text)
    {
        var colour = cue switch
        {
            CueKind.Pause => Color.FromRgb(0xF5, 0xA6, 0x23),
            CueKind.Demo => Color.FromRgb(0xB3, 0x7F, 0xEB),
            _ => Color.FromRgb(0x4A, 0xA8, 0xFF),
        };
        var size = Math.Max(14, settings.FontSize * 0.5);
        return new Border
        {
            Background = new SolidColorBrush(colour),
            CornerRadius = new CornerRadius(size),
            Padding = new Thickness(size * 0.7, size * 0.15, size * 0.7, size * 0.2),
            HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 4, 0, settings.FontSize * 0.3),
            Child = new TextBlock { Text = text.ToUpperInvariant(), Foreground = Brushes.Black, FontSize = size, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap },
        };
    }

    private void RebuildLineMap()
    {
        if (blockLayout.Count == 0 || scriptPanel.ActualHeight <= 0) { lineMap = ScrollLineMap.Empty; return; }
        var ys = new List<double>();
        double endY = 0;
        foreach (var (tb, _, count) in blockLayout)
        {
            double top;
            try { top = tb.TranslatePoint(new Point(0, 0), scriptPanel).Y; }
            catch { top = endY; }
            var height = Math.Max(settings.FontSize * settings.LineSpacing, tb.ActualHeight);
            for (var i = 0; i < count; i++)
                ys.Add(top + height * (i / (double)count));
            endY = Math.Max(endY, top + height);
        }
        lineMap = new ScrollLineMap(ys, endY);
    }

    private void ScrollTo(double position)
    {
        if (lineMap.WordCount == 0) return;
        var y = lineMap.YAt(position);
        var guideY = Math.Max(0, scroller.ViewportHeight * GuideBandFraction);
        scroller.ScrollToVerticalOffset(Math.Max(0, y - guideY));
    }

    private void UpdateGuidePosition()
    {
        var top = Math.Max(0, scroller.ActualHeight * GuideBandFraction - guideBand.Height * 0.35);
        guideBand.Margin = new Thickness(0, top, 0, 0);
        guideBand.Height = Math.Max(42, settings.FontSize * settings.LineSpacing * 1.15);
    }

    private void OnHeaderDrag(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is Button) return;
        if (e.LeftButton == MouseButtonState.Pressed)
        {
            try { DragMove(); SnapIfNeeded(); RememberFrame(); } catch { }
        }
    }

    private void OnScriptWheel(object sender, MouseWheelEventArgs e)
    {
        e.Handled = true;
        var deltaWords = -Math.Sign(e.Delta) * 3.0;
        OnAction?.Invoke(new TeleprompterUiAction.Nudge(deltaWords));
    }

    private void OnKeyPressed(object sender, KeyEventArgs e)
    {
        var ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        switch (e.Key)
        {
            case Key.Space: OnAction?.Invoke(new TeleprompterUiAction.PlayPause()); e.Handled = true; break;
            case Key.Up: OnAction?.Invoke(new TeleprompterUiAction.Nudge(-3)); e.Handled = true; break;
            case Key.Down: OnAction?.Invoke(new TeleprompterUiAction.Nudge(3)); e.Handled = true; break;
            case Key.PageUp: OnAction?.Invoke(new TeleprompterUiAction.Nudge(-15)); e.Handled = true; break;
            case Key.PageDown: OnAction?.Invoke(new TeleprompterUiAction.Nudge(15)); e.Handled = true; break;
            case Key.Home: OnAction?.Invoke(new TeleprompterUiAction.Top()); e.Handled = true; break;
            case Key.End: OnAction?.Invoke(new TeleprompterUiAction.End()); e.Handled = true; break;
            case Key.Escape: OnAction?.Invoke(new TeleprompterUiAction.Close()); e.Handled = true; break;
            case Key.V when ctrl: OnAction?.Invoke(new TeleprompterUiAction.Paste()); e.Handled = true; break;
        }
    }

    private void OnDropped(object sender, DragEventArgs e)
    {
        if (e.Data.GetDataPresent(DataFormats.FileDrop) && e.Data.GetData(DataFormats.FileDrop) is string[] files && files.Length > 0)
        {
            OnAction?.Invoke(new TeleprompterUiAction.ImportFile(files[0]));
            e.Handled = true;
        }
        else if (e.Data.GetDataPresent(DataFormats.Text) && e.Data.GetData(DataFormats.Text) is string text && !string.IsNullOrWhiteSpace(text))
        {
            OnAction?.Invoke(new TeleprompterUiAction.LoadText(text));
            e.Handled = true;
        }
    }

    private void ShowSectionsMenu()
    {
        if (currentSections.Count == 0) return;
        var menu = new ContextMenu();
        for (var i = 0; i < currentSections.Count; i++)
        {
            var index = i;
            var item = new MenuItem { Header = currentSections[i].Title };
            item.Click += (_, _) => OnAction?.Invoke(new TeleprompterUiAction.JumpSection(index));
            menu.Items.Add(item);
        }
        menu.PlacementTarget = sectionsButton;
        menu.IsOpen = true;
    }

    private void RememberFrame()
    {
        if (suppressScrollSave || !IsVisible) return;
        var monitors = OverlayWindow.Monitors();
        if (monitors.Count == 0) return;
        var visibles = monitors.Select(m => new PrompterRect(m.X / m.Scale, m.Y / m.Scale, m.Width / m.Scale, m.Height / m.Scale)).ToList();
        var current = new PrompterRect(Left, Top, Width, Height);
        var idx = TeleprompterPlacement.BestDisplay(current, visibles);
        if (idx is not { } i) return;
        SaveFrame(MonitorKey(monitors[i]), current);
    }

    private static string MonitorKey(MonitorInfo m) => $"{m.X},{m.Y},{m.Width},{m.Height}";

    private PrompterRect? LoadSavedFrame(string key)
    {
        try
        {
            if (!File.Exists(framesFile)) return null;
            var map = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(framesFile));
            return map != null && map.TryGetValue(key, out var raw) ? TeleprompterPlacement.Decode(raw) : null;
        }
        catch { return null; }
    }

    private void SaveFrame(string key, PrompterRect frame)
    {
        try
        {
            Dictionary<string, string> map = new();
            if (File.Exists(framesFile))
                map = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(framesFile)) ?? new();
            var encoded = TeleprompterPlacement.Encode(frame);
            if (map.TryGetValue(key, out var existing) && existing == encoded) return;
            map[key] = encoded;
            Directory.CreateDirectory(Path.GetDirectoryName(framesFile)!);
            File.WriteAllText(framesFile, JsonSerializer.Serialize(map));
        }
        catch { }
    }

    private static Button ChipButton(string text, Action click)
    {
        var b = new Button
        {
            Content = text,
            FontSize = 11,
            Padding = new Thickness(7, 2, 7, 2),
            Margin = new Thickness(2, 0, 2, 0),
            Foreground = Brushes.White,
            Background = new SolidColorBrush(Color.FromArgb(65, 255, 255, 255)),
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            Focusable = false,
        };
        b.Click += (_, _) => click();
        return b;
    }

    private static Button SmallButton(string text, Action click)
    {
        var b = new Button
        {
            Content = text,
            FontSize = 11,
            Padding = new Thickness(5, 2, 5, 2),
            Margin = new Thickness(2, 0, 2, 0),
            Foreground = Brushes.White,
            Background = new SolidColorBrush(Color.FromArgb(50, 255, 255, 255)),
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            Focusable = false,
        };
        b.Click += (_, _) => click();
        return b;
    }

    private static void UpdateModeChip(Button btn, bool active) =>
        btn.Background = new SolidColorBrush(active ? Color.FromArgb(180, 56, 130, 246) : Color.FromArgb(55, 255, 255, 255));

    private static Color ToColor(RGBA c) =>
        Color.FromRgb((byte)Math.Clamp(Math.Round(c.R * 255), 0, 255), (byte)Math.Clamp(Math.Round(c.G * 255), 0, 255), (byte)Math.Clamp(Math.Round(c.B * 255), 0, 255));
}
