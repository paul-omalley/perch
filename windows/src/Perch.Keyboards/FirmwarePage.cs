using System.IO;
using System.Windows;
using Microsoft.Win32;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using KeychronProtocol = Perch.Keyboards.Core.Keychron;

namespace Perch.Keyboards;

/// <summary>
/// What firmware a keyboard runs, and how a firmware file compares with it. Read only: Perch for Windows never writes firmware (see <see cref="WhyNotFlashing"/>). Everything on it
/// is a read, so it is safe to open at any time; the file check reads a file you choose and writes nothing, anywhere.
/// </summary>
internal sealed class FirmwarePage : BoardPage
{
    private string? fileName;
    private int fileBytes;
    private string? fileHash;
    private DateTime? fileBuilt;
    private string? fileProblem;

    public FirmwarePage(KeyboardBoard board) : base(board) { }

    public override string Id => "keyboards.firmware";
    public override string Title => "Firmware";
    public override SymbolRegular Icon => SymbolRegular.DeveloperBoard24;
    public override int Order => 31;
    public override string? Subtitle => "What the keyboard runs, and whether a firmware file is newer.";

    /// <summary>The one paragraph that says plainly why this page does not update anything, so nobody wonders.</summary>
    internal const string WhyNotFlashing =
        "Perch for Windows reads a keyboard's firmware but does not write it, and this is on purpose. A Keychron updates over USB through the chip's own bootloader, and Windows has no driver "
        + "for that bootloader until you install one (ST's DFU driver, or WinUSB through a tool such as Zadig): a system change Perch will not make for you. Writing firmware is also the one "
        + "thing here that cannot be read back and put right with Undo, and it has not been tried on a real keyboard from Windows. The Mac version does it, with the same checks, because "
        + "macOS needs no driver and it was proved on hardware there. On Windows, use the maker's own updater, which handles the driver, and use this page to check the file first.";

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        Board.LoadFirmware();
        if (Board.IsKeychron) Board.LoadKeychron();
    }

    protected override bool NeedsRedraw(BoardChange change) => change is BoardChange.Loaded or BoardChange.Problem or BoardChange.Firmware or BoardChange.Keychron;

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, "Firmware");
        if (NotReady(header) is { } waiting) return waiting;
        var parts = new List<UIElement>
        {
            Installed(),
        };
        if (Board.IsKeychron) parts.Add(FileCheck());
        parts.Add(Updating());
        return Ui.ScrollPage(header, parts.ToArray());
    }

    // ---- what is on the keyboard

    private FirmwareBuild? InstalledBuild => Board.Keychron?.Firmware is { } text ? FirmwareBuild.ParseKeychron(text) : null;

    private UIElement Installed()
    {
        var rows = new List<UIElement>();
        var state = Board.State;
        rows.Add(Ui.Row("Keyboard protocol", null, Ui.Text(state == null ? "unknown" : $"VIA {state.ProtocolVersion}", 13, secondary: true)));
        if (Board.IsVial && Board.VialExtras is { } extras)
            rows.Add(Ui.Row("Vial", null, Ui.Text($"Protocol {Board.VialProtocol}" + (string.IsNullOrWhiteSpace(extras.FirmwareText) ? "" : ", " + extras.FirmwareText), 13, secondary: true)));
        if (Board.Firmware == null && Board.Keychron == null && !Board.IsVial)
            rows.Add(Ui.Row("Firmware", null, Ui.Text("Reading...", 13, secondary: true)));
        else
            foreach (var (name, value) in FirmwareText.Installed(InstalledBuild, Board.Keychron?.Chip, Board.Keychron?.Bootloader ?? KeychronProtocol.Bootloader.Unknown, Board.Firmware?.Chips, Board.Firmware?.Standard))
                if (!(Board.IsVial && name == "Firmware" && value == "The keyboard does not report a version"))
                    rows.Add(Ui.Row(name, null, Ui.Text(value, 13, secondary: true)));
        rows.Add(Ui.Row("Definition", "Where Perch got this keyboard's key layout and menus.", Ui.Text(Board.DefinitionSource, 13, secondary: true)));
        return Ui.Section("On the keyboard now", "Read from the keyboard when this page opened. Nothing is written.", rows.ToArray()).Anchor("device.firmware");
    }

    // ---- a firmware file (a Keychron's)

    private UIElement FileCheck()
    {
        var rows = new List<UIElement>
        {
            Ui.Row("Firmware file", "Choose the .bin you downloaded for your model. Perch only reads it: it works out its size, a fingerprint, when it was built and whether that is newer than the keyboard's.",
                Ui.Horizontal(Ui.ButtonFor("Choose a file...", ChooseFile, SymbolRegular.Document24),
                              Ui.ButtonFor("Keychron's firmware pages", () => OpenLink(FirmwareText.KeychronPagesUrl), SymbolRegular.Open24))),
        };
        if (fileProblem != null) rows.Add(Ui.Notice(fileProblem, StatusTone.Bad));
        if (fileName != null)
        {
            var installed = InstalledBuild;
            var age = installed == null ? FirmwareAge.Unknown : FirmwareAges.Exact(fileBuilt, installed);
            rows.Add(Ui.Row(fileName, $"{fileBytes:N0} bytes · SHA-256 {fileHash![..16]}..." + (fileBuilt is { } b ? $" · built {b.ToLocalTime():d MMM yyyy, h:mm tt}" : " · carries no build date"), new System.Windows.Controls.Border()));
            rows.Add(Ui.Notice(FirmwareAges.Describe(age), age is FirmwareAge.Newer ? StatusTone.Good : age == FirmwareAge.Same ? StatusTone.Info : StatusTone.Warning));
            foreach (var doubt in FirmwareText.Doubts(fileName, Board.Title, age).Where(d => d.StartsWith("The file's name", StringComparison.Ordinal))) rows.Add(Ui.Notice(doubt, StatusTone.Warning));
        }
        return Ui.Section("Check a firmware file", "Does this file look right for the keyboard, and is it newer?", rows.ToArray());
    }

    private void ChooseFile()
    {
        var dialog = new OpenFileDialog { Filter = "Firmware (*.bin)|*.bin|All files (*.*)|*.*", Title = "Choose the firmware file to check" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            var info = new FileInfo(dialog.FileName);
            if (info.Length > 4 * 1024 * 1024) { fileName = null; fileProblem = "That file is too big to be keyboard firmware (over 4 MB), so Perch did not read it."; Redraw(); return; }
            var bytes = File.ReadAllBytes(dialog.FileName);
            fileName = info.Name; fileBytes = bytes.Length; fileHash = FirmwareBuild.Sha256Hex(bytes); fileBuilt = FirmwareBuild.EmbeddedDate(bytes); fileProblem = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { fileName = null; fileProblem = "Perch could not read that file: " + e.Message; }
        Redraw();
    }

    // ---- updating

    private UIElement Updating()
    {
        var panel = new System.Windows.Controls.StackPanel();
        var rows = new List<UIElement>();
        if (Board.VendorId == 0x4F57)
        {
            rows.Add(Ui.Text("QwertyKeys' updater sends four .uf2 files through its own web page using a transfer method that is not documented, so nothing but their own page should write this keyboard's firmware. Lighting has the Update Mode switch the updater needs.", 13, secondary: true));
            rows.Add(Ui.ButtonFor("QwertyKeys' firmware guide for the QK Alice Duo", () => OpenLink(FirmwareText.AliceGuideUrl), SymbolRegular.Info24).WithMargin(0, 8, 0, 0));
        }
        else if (Board.IsKeychron)
        {
            rows.Add(Ui.Text("Update with Keychron's own tool: Keychron Launcher in a browser, or the .bin from Keychron's firmware pages with their updater or QMK Toolbox. To put the keyboard in update mode, switch it to Cable, then plug it in while holding Esc, or press the reset button under the space bar while connecting the cable. Keep a copy of the firmware you are replacing.", 13, secondary: true));
        }
        else
        {
            rows.Add(Ui.Text("Use the maker's own updater for this keyboard.", 13, secondary: true));
        }
        rows.Add(Ui.Notice(WhyNotFlashing, StatusTone.Info).WithMargin(0, 10, 0, 0));
        foreach (var r in rows) panel.Children.Add(r);
        return Ui.Section("Updating", null, panel);
    }
}
