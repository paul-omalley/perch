# Perch for Windows: how a feature plugs in

Read this first if you are building a feature module. It is the contract between the app shell and the features.

## The shape

```
src/Perch.Core            net8.0           config model, bindings, catalogue, action planner (SHARED, read-only for features)
src/Perch.Platform        net8.0-windows   feature contract, host API, HID layer, Win32, Ui helpers, secrets, log (SHARED, read-only)
src/Perch.Input           net8.0-windows   low-level hooks, raw input, SendInput (owned by the Pointer feature; read-only for the others)
src/Perch.<F>.Core        net8.0           PURE logic of feature F. No Windows calls. Tested on any machine.
src/Perch.<F>             net8.0-windows   the feature: devices, services, WPF pages. References Core, Platform, <F>.Core.
tests/Perch.<F>.Tests     net8.0           xunit tests of <F>.Core (and anything pure)
src/Perch.Windows         the app: shell, tray, engine, ELECOM driver engine. Lists the features in Shell/FeatureHost.cs.
```

Features: `Pointer`, `Logitech`, `Keyboards`, `Sync`, `Devices`. Each already has an empty skeleton in all three projects.
**Only edit files inside your own three projects** (and, for Pointer, `src/Perch.Input`). Need something in a shared project?
Do not edit it: write down what and why in your final report, and work around it inside your own project.

## Hard rules

1. **Nothing can be run here.** This is macOS; the app is Windows. You can only compile (`dotnet build`) and run the pure tests
   (`dotnet test`). Therefore: put every decision that can be tested into `<F>.Core` and test it. Port Swift tests where they exist
   (`~/Developer/trackball-remapper/Tests`). Keep Windows glue thin.
2. **Never leave a build broken.** Build and test your own projects before you finish and fix every error. Warnings in your code
   should be fixed too.
3. **Windows 11, WPF, code only.** No XAML files. Build pages in C# from `Perch.Platform.Ui.Ui` (cards, rows, toggles, sliders, chips,
   notices) so every page looks the same. Colours come from theme resources (the `Ui` helpers do that). Pages must work in light and dark, and from 640 pixels wide (see "Look and feel").
4. **A page must never throw out of `Build`** for ordinary reasons (device missing, file missing): show a `Ui.Notice` instead.
   The shell also catches, but a notice is better than an error page.
5. **Threads.** Hooks and HID read threads are not the UI thread. Touch WPF objects only on the UI thread (`host.RunOnUi`). Hook
   callbacks must return in well under a millisecond: decide, queue, return.
6. **Hardware safety.** Never write to a device at start-up except what the Mac app also does; every write to a device must be caused
   by the user changing a setting, or be a narrow, documented restore of something Perch changed. Write only to the device whose
   setting changed. Never log typed text, macro contents, passwords, or keyboard key presses. Never read from keyboard HID interfaces
   (Windows refuses anyway) except the vendor channels a feature owns (for example VIA's `FF60`).
7. **Australian English, no em dashes** in anything a person reads (UI text, comments, docs, the report).
8. **Config compatibility.** The config file is shared with the Mac app. Read and write the Mac's JSON shapes exactly (see the Swift
   files named in your brief). Typed classes for config sections must keep a `[JsonExtensionData] Dictionary<string, JsonElement>? Extra`
   so fields they do not model survive a save. Use `AppConfig.GetSection<T>(name)` and `SetSection(name, value)`; never replace the
   whole config. Always edit a copy: `ConfigStore.Decode(ConfigStore.Encode(host.Config))`, change it, then `host.UpdateConfig(copy)`.
9. **Do not guess about hardware.** If you are not sure how a protocol detail works, say so in the report and make the code
   defensive (timeouts, validation, log and carry on). A device that does not answer must never hang the app or block the UI thread.
10. **Do not commit or push anything with git.**

## The contract (read the source: `src/Perch.Platform/Features/Feature.cs`)

* `IPerchFeature`: `Id`, `Start(IPerchHost)`, `Stop()`, `Devices()`, `DevicesChanged`, `PagesFor(DeviceInfo)`, `GlobalPages()`.
  `Start` runs on the UI thread and must return quickly (start threads for slow work). `Stop` must restore anything you changed.
* `DeviceInfo`: what you want on the Home page. `Kind` is the config's device kind string (`"mxMaster3S"`, `"kbd-4f57-4110"`).
  Register display names for kinds with `DeviceKinds.RegisterTitle(kind, title)` and USB ids with `DeviceKinds.RegisterUsb(...)`.
* `PerchPage`: one page: `Id` (unique, prefix with your feature name), `Title`, `Icon` (a `SymbolRegular`), `Order`, `Build(PageContext)`.
  Device pages appear in the device sidebar (after the built-in Buttons page) when the user picks one of your devices; that sidebar shows only on a device's pages. Global pages have no sidebar: they are full width and must be reachable from a hub (Presenting, Shared settings, or Your devices under "Manage"; see `ShellLayout` in `Perch.Core.Design`).
* `IPerchHost` (what you are given): config read and update, `ConfigChanged`, current app, pause state, `Resolved(device)` (the bindings
  in force, already planned for Windows), `Fire(TriggerEvent)` (report a button or notch from a device you read yourself),
  `RegisterActionHandler` plus `ActionPlanner.RegisterKind` (own an action kind such as `scrollMode`), `AddPointerFilter` (see
  `IPointerFilter`), `RawMouseMove`, `RecentMouse`, `RunOnUi`, `Secrets`, `DataDir`.
* Own an **action kind**: register a planner `ActionPlanner.RegisterKind("haptic", spec => new FeaturePlan("logitech", "haptic", spec))`
  in your core's static registration (call it from `Start`, and from tests) and a handler `host.RegisterActionHandler(...)`. The
  handler's `Down`/`Up` are called when the control goes down and up, on the engine's worker thread (not the UI thread).
* Triggers from your devices: `host.Fire(new TriggerEvent(deviceKind, new Trigger(Trigger.Control, cid), down, instant))`. To know
  whether to swallow or divert a control, ask `host.Resolved(deviceKind).IsBound(trigger)`; re-check when `ConfigChanged` or `AppChanged` fires.
* Raw HID: `Perch.Platform.Hid` has `HidEnumerator.List()`, `HidDevice.Open(info)` (reads on a thread, `Write`, `SetFeature`, `GetFeature`,
  `Request` for request/reply protocols) and `HidWatcher.Instance` (arrival and removal). Report buffers start with the report id byte.
  Windows refuses to open mouse and keyboard collections for ordinary apps; vendor collections (usage pages `FF00`, `FF43`, `FF60`) open fine.

## Look and feel (mirror the Mac app, in Windows 11 clothes)

The look is written down once for both platforms in `../../docs/design-system.md` (tokens, type, motion, navigation, undo, search, drag to reorder) and
`../../docs/home-design.md` (Home). The Windows layer builds it from the tested numbers in `Perch.Core.Design` (`PerchPalette`, `PerchTypeScale`, `PerchMotionTokens`,
`NavigationBackStack`, `ReorderMath`, `ResponsiveLayout`) and `Perch.Platform/Ui`. Quiet cards with a hairline edge (radius 16), status chips, plain
sentences, no jargon. Use `Ui.Section(title, description, rows...)` for groups, `Ui.ToggleRow`, `Ui.SliderRow`, `Ui.ComboRow`, `Ui.TextRow`,
`Ui.Row(label, description, control)`, `Ui.ButtonFor`, `Ui.Chip`, `Ui.Notice`, `Ui.ScrollPage(column, header, content...)`. Controls come from
WPF-UI (Fluent) and pick up Mica, light and dark automatically.

What every page and feature gets from the platform, and must use rather than reinvent:

* **Tokens.** `PerchTheme` puts the palette (`PerchWindowBrush`, `PerchCardBrush`, `PerchPrimaryBrush`, `PerchSecondaryBrush`, `PerchTertiaryBrush`, `PerchHairlineBrush`,
  `PerchAccentBrush` and friends) in the application resources, light and dark, and overrides `TextFillColorSecondaryBrush`, `TextFillColorTertiaryBrush`, `CardBackgroundFillColorDefaultBrush`
  and `CardStrokeColorDefaultBrush` with the contrast-checked values (4.5 to 1 on the window and the card), so the old keys read well too. Always use
  `SetResourceReference` (a brush looked up once would not follow light and dark). Nothing is drawn below 12 (`Ui.Text` raises a smaller size to 12). Large titles use
  `PerchText.Line(style, ...)`, which sets the tracking (`TrackedText`); everything else is a plain `TextBlock`. In a Windows high contrast theme the tokens map onto the system colours.
* **One header.** `Ui.PageHeader(title, subtitle)` is the page's only title (no spaced wordmark). The way back is the shell's and is named for where it goes; do not add a
  "Home" button to a page. `Alt+Left`, Backspace (outside a text box) and the mouse's back button go back; `Ctrl+K` is Search; `Alt+Home` is Home; `Ctrl+1`, `Ctrl+2` and `Ctrl+3` open Presenting, Shared settings and Your devices.
* **Narrow windows.** The window is as narrow as 640. `Ui.Row` and `PageRows.Slider` put their control under the label when the row is under 520 wide (`Ui.StackWhenNarrow` for a row of your own);
  `Ui.ScrollPage` pads 24, or 16 when narrow, and centres a column (`Ui.FormColumn` 760, `Ui.HubColumn` 1020, `Ui.WideColumn` 1280). Never give a row a fixed width that is
  wider than a narrow page; draw a picture that must be big in a `Viewbox`.
* **Tappable custom surfaces** are a `PressSurface` (a real `Button`: press to 97 percent and 70 percent, hover fill, accent focus ring for the keyboard, Enter and Space, UI Automation Invoke).
  For a surface that cannot be one (a key cap with its own rotation) call `.Attach()` (`PressFeedback`). Do not hand-roll `MouseLeftButtonUp` on a `Border`.
* **Motion** goes through `PerchMotion` (`To`, `Fade`, `SlidePages`): eased 150 to 250 ms, instant when Windows has "Show animations" off, a cross-fade in a high contrast theme.
* **Working.** Anything that takes a noticeable moment is `Working.Button(text, async work)` (a spinner in the icon's place, ignores a second press, at least a quarter of a second)
  or `Working.Busy(text)` when the page is built while it is under way.
* **Undo instead of "are you sure?".** A deletion that can be restored exactly acts at once: take what you are about to replace (`ConfigUndo.Capture` in `Perch.Pointer.Core`, or the raw section),
  make the change, then `UndoableEdit.Do(host, "Deleted Coding", cfg => ConfigEdits.DeleteWorkspace(id, cfg) is { } undo ? undo.Restore : null)` or `UndoableEdit.Offer(host, message, restore)`.
  The toast stays ten seconds, is read out, and a newer toast replaces it. Keep a confirmation for what writes to hardware, forgets a secret, or replaces every setting
  (the list is in `../../docs/design-system.md`). `ToastCenter.Show` is for a plain "Done".
* **Search.** Tag the row of every setting `Search` knows with `.Anchor("id")` (the id is in `Perch.Pointer.Core/SearchCatalog.cs`; a test, `SearchAnchorSourceTests`, fails if a catalogue id has no row).
  A page that shows its settings in parts implements `IAnchorAware.Prepare(anchor)` to open the right part. New pages and settings go in `SearchCatalog`; a page's Search id is in `SearchCatalog.WindowsPageIds`.
* **Drag to reorder** is `ReorderableColumn<T>` (a handle at the left, `ReorderMath` underneath). Give it the model, a row builder, a name, and a callback that changes the model once; do not rebuild the page from that callback.
  The handle also takes Alt+Up and Alt+Down and has a menu (Move to the top, up, down, to the bottom), which is how a screen reader reorders (WPF has no named custom actions). No arrow buttons.
* **Previews** are drawings docked under a page (`PreviewDock`, or a `PreviewDockHost` the page fills and empties): `RingPreview`, `FindMyPointerPreview`, `MirrorPreview`, `PenPreview` and the key caps
  (`Perch.Pointer/Pages/Previews.cs`). They use the real renderers (`RingArtwork`, `KeyCapsLayer`, `PictureAdjust`).

### The tray icon

The picture near the clock (six choices, default Bird, plus Keep Awake's amber mark) is drawn by pure code in `Perch.Core/Tray` and set on Perch Settings next to the Keep Awake style; see `tray-icon.md`.
A feature that wants to change what the tray shows should ask `TrayIcon` to redraw rather than draw its own icon, and never touch `Assets/Perch.ico`, which is the app icon.

### Sliders are typeable

Never build a bare `Slider` with a text label. `Ui.SliderRow` (and `PageRows.Slider` on the Pointer pages) put a click-to-type number beside the
slider; for a layout of your own call `TypableSlider.Field(slider, title, format, step, width)` and put the field where the label would go. It
is an `EditableNumber` of one fixed width, so nothing moves when it opens. Click the number to type (or Tab to it and press Enter, Space or F2); Enter,
Tab or clicking away applies, Esc cancels. The text goes through `Perch.Core.Devices.NumberEntry`: spaces, a trailing unit or `%`, thousands
commas and a decimal point or comma are accepted, anything else puts the number back quietly. The value is then limited to the slider's range
and moved to the nearest multiple of its step counted from the minimum, and a short orange note ("Limited to 95", "Rounded to 0.5") shows beside the field for
four seconds. The result is set on the slider, so your change handler runs once, exactly as for a drag: a row that writes to hardware and waits for
the drag to stop (Vial settings) keeps its own wait and sends once. The row works in its own units (a percent shown, a fraction stored), so
the typed number is in what the slider shows. A format that is not a number ("Click or Esc" for 0) is shown as it is and the field opens with the
number. The field's accessible name is the row title and its range. A slider over a list of choices uses `Ui.ChoiceSliderRow`, which snaps a typed number to the nearest choice.
Text boxes for whole numbers (macro repeat counts and waits) read what is typed with `NumberEntry.Resolve` too.

## How to build and test (several people build at once: follow this exactly)

```sh
export DOTNET_ROOT=/private/tmp/claude-502/-Users-paul-omalley-DDRepos-Obsidian-Vault/a586a7da-3c2c-43f5-87cb-8be196367775/scratchpad/dotnet-sdk
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 PATH=$DOTNET_ROOT:$PATH
cd ~/Developer/trackball-remapper/windows
# the shared projects (Core, Platform, Input) are already built; do not rebuild them. Use --no-dependencies:
dotnet build src/Perch.<F>.Core --no-dependencies
dotnet test  tests/Perch.<F>.Tests -p:BuildProjectReferences=false   # runs against the built Core outputs (SDK 8.0.426 rejects --no-dependencies on test)
dotnet build src/Perch.<F> --no-dependencies             # the Windows part (compile check)
```

If `--no-dependencies` fails because a referenced project is not built yet, build that one project the same way
(`dotnet build src/Perch.Core --no-dependencies` etc.) but never run a plain `dotnet build` on a project that pulls in
other people's projects, and never build `Perch.Windows` or the whole solution. The lead does that.

## What to report when you finish (under 700 words)

1. What you built, by file. 2. What the tests cover and their count. 3. Every assumption about hardware or Windows you could not
verify, in order of risk. 4. Anything you needed from a shared project and worked around. 5. What is left undone and why.
Also write `windows/docs/<feature>.md` (what it does, the data it stores, how to test it on the PC step by step, what to check).
