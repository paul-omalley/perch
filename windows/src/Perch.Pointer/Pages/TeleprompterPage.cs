using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Teleprompter;
using Perch.Pointer.Core.V2;
using Perch.Pointer.Teleprompter;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = System.Windows.Controls.TextBox;

namespace Perch.Pointer.Pages;

/// <summary>
/// Teleprompter settings page: live window controls, mode/pace/clicker/appearance/capture/voice/shortcut anchors,
/// script library management (import PDF/Word/PPTX/HTML/RTF/Markdown/text, paste, rename, pin, reload, delete),
/// cleaner options with "what was removed", and local Whisper.net speech model management.
/// </summary>
internal sealed class TeleprompterPage : PresentingPageBase
{
    private TeleprompterSettings local = new();
    private string? notice;
    private StatusTone noticeTone = StatusTone.Info;
    private string? captureNotice;
    private string finishMinutesInput = "";
    private string? finishNote;
    private readonly Dictionary<string, double> downloadProgress = new(StringComparer.Ordinal);
    private readonly Dictionary<string, CancellationTokenSource> downloadTokens = new(StringComparer.Ordinal);
    private IReadOnlyList<ScriptSummary> libraryRows = Array.Empty<ScriptSummary>();
    private bool libraryLoaded;

    public override string Id => "pointer.shared.teleprompter";
    public override string Title => "Teleprompter";
    public override SymbolRegular Icon => SymbolRegular.TextAlignJustifyLow24;
    public override int Order => 36;
    protected override string Detail => "A floating script reader for presenting, with Manual, Pace and local Voice follow.";

    protected override void Watch(Action changed, out Action stop)
    {
        var svc = PointerFeature.Current?.Teleprompter;
        if (svc == null) { stop = () => { }; return; }
        Action onState = changed;
        Action onLib = () => { ReloadLibrary(changed); };
        Action<TeleprompterVoiceStatusText.Status> onVoice = _ => changed();
        svc.StateChanged += onState;
        svc.LibraryChanged += onLib;
        svc.VoiceStatusChanged += onVoice;
        if (!libraryLoaded) ReloadLibrary(changed);
        stop = () =>
        {
            svc.StateChanged -= onState;
            svc.LibraryChanged -= onLib;
            svc.VoiceStatusChanged -= onVoice;
        };
    }

    public override void Closed()
    {
        foreach (var cts in downloadTokens.Values) { try { cts.Cancel(); cts.Dispose(); } catch { } }
        downloadTokens.Clear();
        base.Closed();
    }

    private void W(Action<TeleprompterSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateTeleprompter(c, change));
        if (rebuild) Rebuild();
    }

    private void SetNotice(string? message, StatusTone tone = StatusTone.Info)
    {
        notice = message;
        noticeTone = tone;
        Rebuild();
    }

    private void ReloadLibrary(Action changed)
    {
        var svc = PointerFeature.Current?.Teleprompter;
        if (svc == null) return;
        libraryLoaded = true;
        Task.Run(() =>
        {
            var items = svc.Library.List().Select(s =>
            {
                var exists = s.SourcePath != null && File.Exists(s.SourcePath);
                return ScriptSummary.From(s, exists);
            }).ToList();
            Host.RunOnUi(() => { libraryRows = items; changed(); });
        });
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.Teleprompter(Host.Config);
        var s = local;
        var svc = PointerFeature.Current?.Teleprompter;

        if (svc == null)
        {
            yield return Ui.Notice("Perch's teleprompter is not running right now. Restart Perch and open this page again.", StatusTone.Info);
            yield break;
        }

        if (notice != null)
            yield return Ui.Notice(notice, noticeTone);

        // Live controls
        var openTitle = svc.CurrentTitle ?? "No script open";
        var summary = TeleprompterPageText.Summary(svc.OpenWordCount, s.Wpm);
        var place = TeleprompterPageText.Place(svc.Position, svc.OpenWordCount);
        yield return Ui.Section(null, $"{openTitle}. {summary}. {place}.",
            Ui.Row("Teleprompter window", svc.IsShowing ? "Showing on screen." : "Hidden.",
                Ui.Horizontal(
                    Ui.ButtonFor(svc.IsShowing ? "Hide" : "Show", () => { svc.Toggle(); Rebuild(); }, accent: !svc.IsShowing),
                    Ui.ButtonFor(svc.IsRunning ? "Pause" : "Play", () => { svc.TogglePlay(); Rebuild(); }),
                    Ui.ButtonFor("Start from the top", () => { svc.StartFromTop(); Rebuild(); }))));

        // Mode, Pace and Clicker
        var modes = new[] { TeleprompterMode.Manual, TeleprompterMode.Pace, TeleprompterMode.Voice };
        var modeIdx = Math.Max(0, Array.IndexOf(modes, s.Mode));
        var finishBox = new TextBox { Text = finishMinutesInput, Width = 80, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
        finishBox.TextChanged += (_, _) => finishMinutesInput = finishBox.Text;

        yield return Ui.Section("Reading", null,
            Ui.ComboRow("Mode", "Manual moves by hand, Pace scrolls steadily, and Voice listens locally with Whisper.",
                modes, modeIdx, m => m.Title(), m => { svc.SetMode(m); local.Mode = m; Rebuild(); }).Anchor("teleprompter.mode"),
            Ui.SliderRow("Pace", "Words a minute in Pace mode (60 to 300).",
                TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm, s.Wpm,
                v => W(t => t.Wpm = (int)Math.Round(v)), v => $"{Math.Round(v):0}", step: 1, unit: "wpm").Anchor("teleprompter.pace"),
            Ui.Row("Finish in", finishNote ?? "Set a target duration (for example 5 or 4:30) to calculate the pace.",
                Ui.Horizontal(finishBox, Ui.ButtonFor("Apply", () => ApplyFinishIn(svc)))),
            Ui.ToggleRow("Count 3, 2, 1", "Count in before Pace mode starts moving after opening a script.",
                s.Countdown, v => W(t => t.Countdown = v)),
            Ui.ToggleRow("A clicker press moves a sentence", "Off: a clicker press moves a whole paragraph.",
                s.ClickerStepsBySentence, v => W(t => t.ClickerStepsBySentence = v)).Anchor("teleprompter.clicker"),
            Ui.ToggleRow("Follow my slides", "Page Up, Page Down and the arrows in your slideshow jump to the matching \"# Slide N\". Jump by section to correct the count.",
                s.FollowSlides, v => W(t => t.FollowSlides = v)));

        // Appearance
        var textHex = s.TextColor.ToHex();
        var bgHex = s.BackgroundColor.ToHex();
        var textHexBox = new TextBox { Text = textHex, Width = 96, VerticalAlignment = VerticalAlignment.Center };
        textHexBox.LostFocus += (_, _) => { if (Colour.FromHex(textHexBox.Text) is { } c) W(t => t.TextColor = new RGBA(c.R, c.G, c.B, 1)); };
        var bgHexBox = new TextBox { Text = bgHex, Width = 96, VerticalAlignment = VerticalAlignment.Center };
        bgHexBox.LostFocus += (_, _) => { if (Colour.FromHex(bgHexBox.Text) is { } c) W(t => t.BackgroundColor = new RGBA(c.R, c.G, c.B, 1)); };

        yield return Ui.Section("Appearance", null,
            Ui.SliderRow("Text size", "Size of the script text (24 to 160 pt).",
                TeleprompterSettings.MinFontSize, TeleprompterSettings.MaxFontSize, s.FontSize,
                v => W(t => t.FontSize = v), v => $"{Math.Round(v):0}", step: 2, unit: "pt").Anchor("teleprompter.look"),
            Ui.SliderRow("Opacity", "How solid the window is (20 to 100%).",
                TeleprompterSettings.MinOpacity, TeleprompterSettings.MaxOpacity, s.Opacity,
                v => W(t => t.Opacity = v), v => $"{Math.Round(v * 100):0}%", step: 0.05),
            Ui.SliderRow("Line spacing", "Line height as a multiple of text size (1 to 2.5).",
                TeleprompterSettings.MinLineSpacing, TeleprompterSettings.MaxLineSpacing, s.LineSpacing,
                v => W(t => t.LineSpacing = v), v => $"{v:0.0}x", step: 0.1),
            Ui.SliderRow("Side margins", "Space on either side of the text (0 to 200 pt).",
                TeleprompterSettings.MinSideMargin, TeleprompterSettings.MaxSideMargin, s.SideMargin,
                v => W(t => t.SideMargin = v), v => $"{Math.Round(v):0}", step: 5, unit: "pt"),
            Ui.Row("Text colour", "Hex colour (for example #FFFFFF).", textHexBox),
            Ui.Row("Background colour", "Hex colour (for example #000000).", bgHexBox),
            Ui.ToggleRow("Reading band", "Highlight the active reading line.", s.GuideBand, v => W(t => t.GuideBand = v)),
            Ui.ToggleRow("Mirror the text", "Flip horizontally for beam-splitter glass in front of a camera lens.", s.Mirror, v => W(t => t.Mirror = v)),
            Ui.ToggleRow("Snap to the top", "Snap to the top centre of the display under the camera when released.", s.SnapToTop, v => W(t => t.SnapToTop = v)),
            Ui.ToggleRow("Click-through", "Let clicks pass through the teleprompter window.", s.ClickThrough, v => W(t => t.ClickThrough = v)));

        // Privacy / Capture
        yield return Ui.Section("Screen sharing", captureNotice,
            Ui.ToggleRow("Hide from screen sharing", "Uses Windows WDA_EXCLUDEFROMCAPTURE to keep the script out of shares and recordings.",
                s.ExcludeFromCapture, v => W(t => t.ExcludeFromCapture = v)).Anchor("teleprompter.capture"),
            Ui.Row("Test capture", "Checks whether Windows accepts the screen-sharing exclusion flag on this PC.",
                Ui.ButtonFor("Run test", () => _ = RunCaptureTestAsync(svc))));

        // Voice mode (Whisper.net)
        var installed = svc.Models.Installed.ToHashSet(StringComparer.Ordinal);
        var chosenModel = TeleprompterModelText.Chosen(s.VoiceModel);
        var (statusText, statusWarn) = TeleprompterVoiceStatusText.Line(svc.VoiceStatus, installed, chosenModel);
        var mics = new List<(string Id, string Name)> { ("", "System default microphone") };
        mics.AddRange(WhisperFollower.ListMicrophones());
        var micIdx = Math.Max(0, mics.FindIndex(m => string.Equals(m.Id, s.MicrophoneID, StringComparison.OrdinalIgnoreCase)));

        var voiceRows = new List<UIElement>
        {
            Ui.Notice(statusText, statusWarn ? StatusTone.Warning : StatusTone.Info).Anchor("teleprompter.voice"),
            Ui.ComboRow("Microphone", "Input device Voice mode listens to.", mics, micIdx, m => m.Name, m => W(t => t.MicrophoneID = m.Id)),
        };
        foreach (var model in WhisperModelCatalog.Models)
        {
            var m = model;
            var isInst = installed.Contains(m.Id);
            var prog = downloadProgress.TryGetValue(m.Id, out var pv) ? (double?)pv : null;
            var sub = TeleprompterModelText.Supporting(m, isInst, isInst ? svc.Models.SizeDescription(m.Id) : null, prog);
            var isChosen = string.Equals(chosenModel, m.Id, StringComparison.Ordinal);

            UIElement actionCtrl;
            if (prog != null)
            {
                actionCtrl = Ui.ButtonFor("Cancel", () => CancelDownload(m.Id));
            }
            else if (isInst)
            {
                actionCtrl = Ui.Horizontal(
                    isChosen ? Ui.Caption("Selected") : Ui.ButtonFor("Use", () => W(t => t.VoiceModel = m.Id, rebuild: true)),
                    Ui.ButtonFor("Remove", () => { svc.Models.Remove(m.Id); Rebuild(); }));
            }
            else
            {
                actionCtrl = Ui.ButtonFor("Download", () => _ = DownloadModelAsync(svc, m.Id));
            }
            voiceRows.Add(Ui.Row(m.DisplayName, sub, actionCtrl));
        }
        yield return Ui.Section("Voice mode", "Speech recognition runs locally via Whisper.net. Nothing is downloaded until you press Download.", voiceRows.ToArray());

        // Script library
        var libRows = new List<UIElement>
        {
            Ui.Row("Add a script", "Import Markdown, text, Word (.docx), PowerPoint notes (.pptx), OpenDocument (.odt), RTF, HTML decks or PDF.",
                Ui.Horizontal(
                    Ui.ButtonFor("Import file…", () => ImportFileDialog(svc), accent: true),
                    Ui.ButtonFor("Paste clipboard", () =>
                    {
                        var err = svc.PasteClipboard();
                        if (err != null) SetNotice(err, StatusTone.Warning);
                    }))),
        };
        if (svc.CurrentScript != null)
        {
            var cleaned = ScriptCleaner.Clean(svc.CurrentScript.Raw, s.Cleaner);
            libRows.Add(Ui.Caption("Open script cleaning: " + TeleprompterPageText.RemovedSummary(cleaned.Removed)));
        }
        var groups = TeleprompterLibraryGroups.Make(libraryRows);
        if (groups.Count == 0)
        {
            libRows.Add(Ui.Caption("No scripts in the library yet."));
        }
        else
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            foreach (var group in groups)
            {
                libRows.Add(Ui.Caption(group.Title));
                foreach (var item in group.Scripts)
                {
                    var id = item.Id;
                    var src = TeleprompterPageText.Source(item.SourcePath, home, item.SourceExists);
                    var sub = $"{TeleprompterPageText.Words(item.RawWordCount)} · {src}";
                    if (!item.Pinned && item.SourcePath == null)
                        sub += " · " + TeleprompterPageText.RecentNote(item.LastOpened, DateTimeOffset.UtcNow);
                    var controls = new List<UIElement>
                    {
                        Ui.ButtonFor("Open", () => _ = OpenLibraryScriptAsync(svc, id)),
                        Ui.ButtonFor(item.Pinned ? "Unpin" : "Pin", () => svc.UpdateScript(id, sc => sc.Pinned = !sc.Pinned)),
                    };
                    if (item.SourcePath != null)
                        controls.Add(Ui.ButtonFor("Reload", () => svc.ReloadFromFile(id)));
                    controls.Add(Ui.ButtonFor("Delete", () => svc.DeleteScript(id)));
                    libRows.Add(Ui.Row(item.Title, sub, Ui.Horizontal(controls.ToArray())));
                }
            }
        }
        yield return Ui.Section("Library", null, libRows.ToArray());

        // Auto-clean toggles
        var c = s.Cleaner;
        yield return Ui.Section("Script cleaning", "Turn rules off if you want notes shown verbatim.",
            Ui.ToggleRow("Remove front matter", "Drops leading --- properties blocks.", c.FrontMatter, v => W(t => t.Cleaner.FrontMatter = v)),
            Ui.ToggleRow("Remove comments", "Drops HTML comments and %% Obsidian comments %%.", c.Comments, v => W(t => t.Cleaner.Comments = v)),
            Ui.ToggleRow("Remove callouts", "Keeps content of Script and Say callouts.", c.Callouts, v => W(t => t.Cleaner.Callouts = v)),
            Ui.ToggleRow("Remove code and query blocks", "Drops fenced code, Dataview and Tasks blocks.", c.CodeAndQueries, v => W(t => t.Cleaner.CodeAndQueries = v)),
            Ui.ToggleRow("Turn wiki links into words", "Reads [[Note|Alias]] as Alias.", c.WikiLinks, v => W(t => t.Cleaner.WikiLinks = v)),
            Ui.ToggleRow("Strip Markdown formatting", "Cleans emphasis, lists, quotes, tables and links.", c.Markdown, v => W(t => t.Cleaner.Markdown = v)),
            Ui.ToggleRow("Show [stage directions]", "Dims square-bracket notes and skips them in Pace and Voice.", c.Directions, v => W(t => t.Cleaner.Directions = v)),
            Ui.ToggleRow("Remove tags, tasks and footnotes", null, c.TagsAndTasks, v => W(t => t.Cleaner.TagsAndTasks = v)),
            Ui.ToggleRow("Remove related sections", "Drops Related, Links and References sections.", c.RelatedSections, v => W(t => t.Cleaner.RelatedSections = v)),
            Ui.ToggleRow("Remove speaker names", "Drops repeated Name: labels from transcripts.", c.SpeakerLabels, v => W(t => t.Cleaner.SpeakerLabels = v)));

        // Global shortcuts
        var labels = new (string Key, string Label)[]
        {
            ("show", "Show or hide"),
            ("playPause", "Play or pause"),
            ("faster", "Faster"),
            ("slower", "Slower"),
            ("back", "Back a sentence"),
            ("nextSection", "Next section"),
            ("voice", "Voice mode on or off"),
            ("clickThrough", "Click-through on or off"),
        };
        var shortcutRows = new List<UIElement>();
        for (var i = 0; i < labels.Length; i++)
        {
            var (key, label) = labels[i];
            var cur = s.Keys.TryGetValue(key, out var k) ? k : null;
            var recorder = new ShortcutRecorder(cur?.KeyCode, cur?.Modifiers ?? new List<string>(), (code, mods) =>
            {
                W(t =>
                {
                    if (code is { } kc) t.Keys[key] = new TeleprompterKey(kc, mods);
                    else t.Keys.Remove(key);
                });
            });
            var row = Ui.Row(label, svc.ShortcutProblem(key), recorder);
            if (i == 0) row.Anchor("teleprompter.shortcuts");
            shortcutRows.Add(row);
        }
        yield return Ui.Section("Keyboard shortcuts", "None are set until you record one.", shortcutRows.ToArray());
    }

    private void ApplyFinishIn(TeleprompterService svc)
    {
        var minutes = TeleprompterPageText.MinutesFrom(finishMinutesInput);
        if (minutes == null)
        {
            finishNote = "Enter a time like 5, 4.5 or 4:30.";
            Rebuild();
            return;
        }
        var result = TeleprompterPageText.Finish(minutes.Value, svc.OpenWordCount);
        if (result == null)
        {
            finishNote = "Open a script first to calculate its pace.";
            Rebuild();
            return;
        }
        finishNote = result.Value.Note;
        W(t => t.Wpm = result.Value.Wpm, rebuild: true);
    }

    private async Task RunCaptureTestAsync(TeleprompterService svc)
    {
        captureNotice = "Checking screen-sharing exclusion…";
        Rebuild();
        var result = await svc.TestCaptureAsync();
        Host.RunOnUi(() => { captureNotice = result.Message; Rebuild(); });
    }

    private async Task DownloadModelAsync(TeleprompterService svc, string modelId)
    {
        var cts = new CancellationTokenSource();
        downloadTokens[modelId] = cts;
        downloadProgress[modelId] = 0;
        Rebuild();
        try
        {
            await svc.Models.DownloadAsync(modelId, p =>
            {
                Host.RunOnUi(() => { downloadProgress[modelId] = p; Rebuild(); });
            }, cts.Token);
            Host.RunOnUi(() =>
            {
                downloadTokens.Remove(modelId);
                downloadProgress.Remove(modelId);
                svc.ClearNeedsModelPrompt();
                if (string.IsNullOrEmpty(local.VoiceModel)) W(t => t.VoiceModel = modelId);
                SetNotice($"Downloaded {WhisperModelCatalog.Model(modelId)?.DisplayName ?? modelId}.", StatusTone.Info);
            });
        }
        catch (OperationCanceledException)
        {
            Host.RunOnUi(() =>
            {
                downloadTokens.Remove(modelId);
                downloadProgress.Remove(modelId);
                Rebuild();
            });
        }
        catch (Exception e)
        {
            Host.RunOnUi(() =>
            {
                downloadTokens.Remove(modelId);
                downloadProgress.Remove(modelId);
                SetNotice(e.Message, StatusTone.Warning);
            });
        }
    }

    private void CancelDownload(string modelId)
    {
        if (downloadTokens.TryGetValue(modelId, out var cts))
        {
            try { cts.Cancel(); } catch { }
        }
    }

    private void ImportFileDialog(TeleprompterService svc)
    {
        var dlg = new OpenFileDialog
        {
            Title = "Import teleprompter script",
            Filter = "Supported scripts|*.md;*.markdown;*.txt;*.docx;*.pptx;*.odt;*.rtf;*.html;*.htm;*.pdf|All files|*.*",
        };
        if (dlg.ShowDialog() != true) return;
        _ = ImportAsync(svc, dlg.FileName);
    }

    private async Task ImportAsync(TeleprompterService svc, string path)
    {
        var err = await svc.ImportFileAsync(path);
        Host.RunOnUi(() =>
        {
            if (err != null) SetNotice(err, StatusTone.Warning);
            else { notice = null; ReloadLibrary(Rebuild); }
        });
    }

    private async Task OpenLibraryScriptAsync(TeleprompterService svc, string id)
    {
        var err = await svc.OpenByIdAsync(id);
        Host.RunOnUi(() =>
        {
            if (err != null) SetNotice(err, StatusTone.Warning);
            else Rebuild();
        });
    }
}
