using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Keyboards;

/// <summary>
/// A live switch-matrix tester for a VIA or Vial keyboard: while this page is open the board is asked for its matrix about 30 times a second (a read; the first one changes nothing),
/// pressed keys light on the drawing (keys a layout option hides included), keys that have been down stay green so every switch can be proved, and Reset starts again.
/// </summary>
internal sealed class MatrixTesterPage : BoardPage
{
    private static readonly Brush PressedFill = Frozen(0xE0, 0x8A, 0x00, 0xE0), SeenFill = Frozen(0x2E, 0xA0, 0x43, 0x80);
    private KeyboardCanvas? canvas;
    private TextBlock? counts;
    private int total;

    public MatrixTesterPage(KeyboardBoard board) : base(board) { }

    private static Brush Frozen(byte r, byte g, byte b, byte a) { var br = new SolidColorBrush(Color.FromArgb(a, r, g, b)); br.Freeze(); return br; }

    public override string Id => "keyboards.matrix";
    public override string Title => "Key tester";
    public override SymbolRegular Icon => SymbolRegular.Grid24;
    public override int Order => 30;
    public override string? Subtitle => "Press keys on the keyboard and watch them light up.";

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        if (Board.State != null) Board.StartMatrixTest();
    }

    protected override void OnClosed() { Board.StopMatrixTest(); canvas = null; counts = null; }

    protected override bool NeedsRedraw(BoardChange change)
    {
        switch (change)
        {
            case BoardChange.Matrix:
                // Lit in place, thirty times a second: the page is not drawn again.
                canvas?.Refresh();
                if (counts != null) counts.Text = CountsText();
                return Board.MatrixNote != shownNote;
            case BoardChange.Loaded:
                Board.StartMatrixTest();
                return true;
            case BoardChange.Problem or BoardChange.Note: return true;
            case BoardChange.Vial: return false;
            default: return false;
        }
    }

    private string? shownNote;

    private string CountsText() => $"Keys down: {Board.Matrix.DownCount}   Most at once: {Board.Matrix.MaxDown}   Seen: {Board.Matrix.Seen.Count} of {total}";

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, "Key tester");
        if (NotReady(header) is { } waiting) return waiting;
        Board.StartMatrixTest();
        shownNote = Board.MatrixNote;
        var parts = new List<UIElement>();
        if (Board.MatrixNote != null) parts.Add(Ui.Notice(Board.MatrixNote, StatusTone.Warning));
        if (Board.IsVial && Board.Unlocked != true)
            parts.Add(Ui.Notice("A Vial keyboard may only report its switches while it is unlocked. If nothing lights, unlock it on the Keys page.", StatusTone.Info));
        parts.Add(Ui.Caption("Reads only: nothing on the keyboard is changed. A key that has been pressed turns green and stays green, so every switch can be tested. Keys that the layout option hides are drawn too.").WithMargin(0, 0, 0, 8));

        var keys = Board.Definition.VisibleKeys(Board.LayoutOptions);
        var hidden = Board.LayoutOptions.Count == Board.Definition.Labels.Count ? ViaHiddenKeys.Find(Board.Definition, Board.LayoutOptions, Board.VialExtras) : new List<HiddenKey>();
        keys.AddRange(hidden.Select(h => h.Key));
        total = keys.Select(k => (k.Row, k.Col)).Distinct().Count();
        canvas = new KeyboardCanvas(keys, k => new KeyLabel($"{k.Row},{k.Col}", KeyKind.Basic), _ => { })
        {
            Paint = k => Board.Matrix.Down.Contains((k.Row, k.Col)) ? PressedFill : Board.Matrix.Seen.Contains((k.Row, k.Col)) ? SeenFill : null,
            // What the switch does on layer 0, in words (a native action by its own name).
            Tip = k => Board.NativeAt(0, k.Row, k.Col) is { } native ? "Layer 0: " + RmkLabels.NameFor(native, Board.Naming)
                : Board.Code(0, k.Row, k.Col) is ushort code ? "Layer 0: " + QmkKeycode.Detail(Board.Shown(code), null, Board.Naming) : null,
        };
        canvas.Refresh();
        counts = Ui.Text(CountsText(), 14, FontWeights.SemiBold);
        parts.Add(Ui.Card(canvas, 14).WithMargin(0, 0, 0, 14));
        parts.Add(counts.WithMargin(2, 0, 0, 8));
        var layoutBox = new ComboBox { Width = 330 };
        layoutBox.Items.Add("Reply layout: automatic");
        layoutBox.Items.Add("Reply layout: rows start at byte 2");
        layoutBox.Items.Add("Reply layout: rows start at byte 3");
        layoutBox.SelectedIndex = Board.MatrixLayoutChoice == null ? 0 : Board.MatrixLayoutChoice == MatrixReplyLayout.From2 ? 1 : 2;
        layoutBox.SelectionChanged += (_, _) => Board.MatrixLayoutChoice = layoutBox.SelectedIndex switch { 1 => MatrixReplyLayout.From2, 2 => MatrixReplyLayout.From3, _ => null };
        parts.Add(Ui.Horizontal(Ui.ButtonFor("Reset", () => Board.ResetMatrixTest(), SymbolRegular.ArrowReset24, accent: true), layoutBox));
        parts.Add(Ui.Caption("If the wrong keys light, or the lit keys jump about, try the other reply layout: keyboards differ in where they put the first row.").WithMargin(2, 6, 0, 0));
        return Ui.ScrollPage(header, parts.ToArray());
    }
}
