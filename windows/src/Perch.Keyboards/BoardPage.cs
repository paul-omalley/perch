using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;

namespace Perch.Keyboards;

/// <summary>
/// A page about one keyboard. It draws itself from the board's state and draws itself again when the board says something changed (keeping the scroll
/// position), so it never shows what the keyboard no longer holds. A page that fails to draw says so instead of throwing.
/// </summary>
internal abstract class BoardPage : PerchPage
{
    protected KeyboardBoard Board { get; }
    protected PageContext? Context { get; private set; }
    private ContentControl? holder;
    private ProgressBar? progressBar;
    private bool closed = true;

    protected BoardPage(KeyboardBoard board) { Board = board; }

    public override FrameworkElement Build(PageContext ctx)
    {
        Context = ctx;
        closed = false;
        progressBar = null;          // a bar from an earlier visit belongs to a page that is gone
        holder = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
        Board.Changed -= OnBoardChanged;
        Board.Changed += OnBoardChanged;
        Board.ClearNote();          // a note from an earlier visit is stale
        OnShown();
        holder.Content = SafeRender();
        return holder;
    }

    public override void Closed()
    {
        closed = true;
        Board.Changed -= OnBoardChanged;
        OnClosed();
        holder = null;
    }

    /// <summary>Called before the page is first drawn: ask the board for what the page needs (this only ever reads).</summary>
    protected virtual void OnShown() { }
    protected virtual void OnClosed() { }
    /// <summary>The computer woke up: drop anything half done (a picker, a recording, an old message). The board is already reading the keyboard again.</summary>
    protected virtual void OnResumed() { }
    protected abstract FrameworkElement Render();

    /// <summary>Does this change need the page drawn again? Progress is handled by the page's own bar.</summary>
    protected virtual bool NeedsRedraw(BoardChange change) => true;

    /// <summary>A progress bar the page shows while the keyboard is being read; registered so progress moves it without redrawing everything.</summary>
    protected void TrackProgress(ProgressBar bar) => progressBar = bar;

    private void OnBoardChanged(BoardChange change)
    {
        if (closed || holder == null) return;
        if (change == BoardChange.Resumed)
        {
            OnResumed();
            Redraw();
            return;
        }
        if (change == BoardChange.Progress)
        {
            if (progressBar != null) { progressBar.Value = Board.Progress; return; }
            if (!Board.Loading) return;      // nothing to show
            Redraw();                        // a read has just started: show it
            return;
        }
        if (!NeedsRedraw(change)) return;
        Redraw();
    }

    protected void Redraw()
    {
        if (closed || holder == null) return;
        var old = holder.Content as ScrollViewer;
        var offset = old?.VerticalOffset ?? 0;
        progressBar = null;
        var content = SafeRender();
        holder.Content = content;
        if (content is ScrollViewer scroll && offset > 0)
            scroll.Loaded += (_, _) => scroll.Dispatcher.BeginInvoke(DispatcherPriority.Loaded, () => scroll.ScrollToVerticalOffset(offset));
    }

    /// <summary>Redraw after the current event has finished (a control that changes the page must not be replaced while it is still handling its own click).</summary>
    protected void RedrawSoon()
    {
        if (closed || holder == null) return;
        holder.Dispatcher.BeginInvoke(DispatcherPriority.Background, Redraw);
    }

    private FrameworkElement SafeRender()
    {
        try { return Render(); }
        catch (Exception e)
        {
            Log.Error($"Keyboard page '{Id}' failed to draw", e);
            return Ui.ScrollPage(Ui.PageHeader(Title), Ui.Notice("This page could not be shown: " + e.Message, StatusTone.Bad));
        }
    }

    /// <summary>The problem and "reading" states every page shows before the keyboard has been read. Null when there is a keyboard to show.</summary>
    protected FrameworkElement? NotReady(FrameworkElement header)
    {
        if (Board.State != null) return null;
        var parts = new List<UIElement>();
        if (Board.Note != null) parts.Add(Ui.Notice(Board.Note, StatusTone.Info));
        if (Board.IsGone)
        {
            parts.Add(Ui.Notice(KeyboardBoard.GoneMessage, StatusTone.Bad));
            return Ui.ScrollPage(header, parts.ToArray());
        }
        if (Board.Problem != null)
        {
            parts.Add(Ui.Notice(Board.Problem, StatusTone.Bad));
            parts.Add(Ui.ButtonFor("Try again", () => Board.Load(), SymbolRegular.ArrowSync24));
        }
        else
        {
            var (element, bar) = KeyboardUi.Working("Reading the keyboard...", Board.Progress, indeterminate: Board.Progress <= 0);
            TrackProgress(bar);
            parts.Add(element);
        }
        parts.Add(Ui.Caption("Perch only reads at this stage; nothing on the keyboard is changed. Settings travel over the USB cable: Bluetooth and the 2.4 GHz receiver do not carry them.").WithMargin(0, 8, 0, 0));
        return Ui.ScrollPage(header, parts.ToArray());
    }

    protected static string PlaceText(int row, int col) => KeyboardBoard.PlaceName(row, col);
}
