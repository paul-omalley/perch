# Perch for Windows

The Windows side of Perch: a tray app that remaps the ELECOM IST Pro's buttons (with no Mouse Assistant running), and the
middle, side, wheel and tilt controls of any mouse, with per-app profiles. It reads and writes the same `config.json` as the
Mac app.

- `src/Perch.Core`: config model, binding resolution, action catalogue and Windows action plans, ELECOM driver byte layouts.
  Pure C#, tested on any OS.
- `src/Perch.Keyboards.Core` and `src/Perch.Keyboards`: VIA and Vial keyboards (keys, settings, tap dance, combos, key overrides, matrix tester), the Key Tester and the Typing Test. See `docs/keyboards.md` and `../docs/vial.md`.
- Always On Top (the real `SetWindowPos` topmost) and Workspaces (named sets of apps and window places, launched with one click) live in `src/Perch.Pointer.Core` and `src/Perch.Pointer`, share `global/windowTools` and `global/workspaces` with the Mac, and have a self check, `Perch.exe --window-tools-check <prefix>`. See `docs/window-tools.md`.
- Zoom and Draw (a still zoom of the display the pointer is on, drawing on it, and a full-screen break timer; three hot keys, a tray submenu, `zoom show`, `draw show`, `break start --minutes 5`) shares `global/zoomTools` with the Mac and has a self check, `Perch.exe --zoom-check <prefix>`. See `docs/zoom-draw.md`.
- `src/Perch.Windows`: the tray app (WinForms): ELECOM engine, hooks, input injection, settings window.
- Every slider is also typeable: click the number beside it, type (units, `%`, thousands commas and a decimal comma are fine), Enter or clicking away applies it, Esc cancels, and a short orange note says if it was limited to the range or rounded to the step. One shared control (`Perch.Platform/Ui/TypableSlider.cs` on `EditableNumber`) and one pure rule set (`Perch.Core/Devices/NumberEntry.cs`, the same as the Mac's `NumberEntry`). See `docs/FEATURE-GUIDE.md`.
- `tests/Perch.Core.Tests`: xunit tests, including a round trip of a real Mac `config.json`.
- `tools/gen_catalog.py`: regenerates `MacCatalog.g.cs` from the Mac app's `ActionCatalog.swift`.
- Design: the vault note "Perch for Windows - Design Spec". Evidence and spike results: "Perch for Windows - Feasibility Assessment".

Build and test (any OS with the .NET 8 SDK):

    dotnet test tests/Perch.Core.Tests
    dotnet build src/Perch.Windows -c Release                              # compile check (Windows targeting works on macOS)
    dotnet publish src/Perch.Windows -c Release -r win-x64 --self-contained -o publish/win-x64

The Windows layer can only be run on Windows; see the README that ships in the zip for the staged bring-up.
`ElecomAgentService.dll` is ELECOM's and is loaded from the installed Mouse Assistant folder. It is never bundled.
