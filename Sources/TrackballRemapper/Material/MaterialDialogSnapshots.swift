import AppKit
import RemapperCore
import SwiftUI

// Pictures of the dialogs, sheets and snackbar as the app shows them (Task 10): `TrackballRemapper --material-snapshot-dialogs <folder>`. Same rules as
// `MaterialSnapshot`: offscreen, nothing started, no config, log, Keychain or defaults read or written, no window shown.
//
// What is real and what is a stand-in: the dialog and sheet CONTENT is the real thing (the words are the real call sites' words, `MaterialDialog` and
// `MaterialSheet` in their native-window form, the Home Quick actions sheet and the photo crop sheet with their real forms, the real `ToastCenter`
// driving a real `MaterialSnackbarCenter` for the snackbar). What an offscreen picture cannot show is the native sheet WINDOW the system draws round a
// sheet (its corners, its shadow, its attachment to the title bar), so `NativeSheetStage` stands in for it with 26 point corners, a shadow and a faint
// dim over the page: an approximation, not a photograph of the system's window.

enum MaterialDialogSnapshots {
    /// Where a snackbar, a sheet or a dialog sits over the page it came from.
    private static let pageSize = CGSize(width: 820, height: 600)

    struct Shot {
        let name: String
        let view: () -> AnyView
        var largestText = false
        var highContrast = false

        init(_ name: String, largestText: Bool = false, highContrast: Bool = false, view: @escaping () -> AnyView) {
            self.name = name; self.largestText = largestText; self.highContrast = highContrast; self.view = view
        }
    }

    /// Every picture, in the order they are written.
    @MainActor static var shots: [Shot] {
        let page = { AnyView(PageBehind()) }
        return [
            Shot("dialog-confirm") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.confirmation("Save to the mouse?", message: "Left: Back\nRight: Forward\nMiddle: Mission Control\nBack: Back\nForward: Forward",
                                                    confirmTitle: "Save to MX Master 3S") {}
                        .dialog(inNativeWindow: true, forcedFocus: .confirm, takesFocus: false)
                })
            },
            Shot("dialog-destructive") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.confirmation("Reset all settings and buttons?", message: "This replaces your button bindings and every setting with the defaults.",
                                                    confirmTitle: "Reset", isDestructive: true) {}
                        .dialog(inNativeWindow: true, forcedFocus: .dismiss, takesFocus: false)
                })
            },
            Shot("dialog-destructive-high", highContrast: true) {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.confirmation("Reset all settings and buttons?", message: "This replaces your button bindings and every setting with the defaults.",
                                                    confirmTitle: "Reset", isDestructive: true) {}
                        .dialog(inNativeWindow: true, forcedFocus: .dismiss, takesFocus: false)
                })
            },
            Shot("dialog-notice") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.notice("That didn't work", message: "The passphrase could not be saved in the Keychain.", systemImage: "exclamationmark.triangle")
                        .dialog(inNativeWindow: true, forcedFocus: .confirm, takesFocus: false)
                })
            },
            // Long text: long title, long button, a message of 15 paragraphs that scrolls inside the dialog.
            Shot("dialog-long-text") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.confirmation("Make the Windows layers match the Mac ones?", message: longMirrorMessage,
                                                    confirmTitle: "Change 24") {}
                        .dialog(inNativeWindow: true, forcedFocus: .confirm, takesFocus: false)
                })
            },
            Shot("dialog-long-text-largest", largestText: true) {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialDialogSpec.confirmation("Put Keychron Q1 Pro Special Edition into update mode?",
                                                    message: "The keyboard stops working as a keyboard until it is updated or unplugged and plugged in again. Perch saves a snapshot of your keys and settings first.",
                                                    confirmTitle: "Save a Snapshot and Enter Update Mode", isDestructive: true) {}
                        .dialog(inNativeWindow: true, forcedFocus: .dismiss, takesFocus: false)
                })
            },
            // The panel `MaterialAlert` runs (no sheet window behind it: it is its own window, so it draws its own shape and shadow).
            Shot("alert-input") {
                AnyView(AlertStage(page: page()) {
                    MaterialAlert.AlertRoot(
                        spec: .confirmation("Keep the Mac awake until when?", message: "Type a time such as 5pm, 5:30 pm or 17:30. If it has already passed today it means tomorrow.",
                                            confirmTitle: "Keep Awake") {},
                        field: MaterialAlertField(label: "Until", placeholder: "5pm", text: ""), onConfirmed: {}, onFinish: {}, submit: {},
                        takesFocus: false)
                })
            },
            Shot("alert-input-error") {
                AnyView(AlertStage(page: page()) {
                    MaterialAlert.AlertRoot(
                        spec: .confirmation("Keep the Mac awake until when?", message: "Type a time such as 5pm, 5:30 pm or 17:30. If it has already passed today it means tomorrow.",
                                            confirmTitle: "Keep Awake") {},
                        field: MaterialAlertField(label: "Until", placeholder: "5pm", text: "tea time", error: "That is not a time Perch understands. Try 5pm, 5:30 pm or 17:30."),
                        onConfirmed: {}, onFinish: {}, submit: {}, takesFocus: false)
                })
            },
            Shot("sheet-quick-actions") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialSheet(title: "Quick actions", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                        QuickActionsEditSheet(store: SettingsStore(config: .default)) {}
                    }
                    .background(.material(MaterialSheetMetrics.container(kind: .centred)))
                })
            },
            Shot("sheet-photo-crop") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialSheet(title: "Drag a box around the mouse", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                        PhotoCropSheet(data: samplePhoto) { _ in }
                    }
                    .background(.material(MaterialSheetMetrics.container(kind: .centred)))
                })
            },
            Shot("sheet-long-text") {
                AnyView(NativeSheetStage(page: page()) {
                    MaterialSheet(title: "Add apps to Presenting with a really long workspace name", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                        LongTextSheetBody()
                    }
                    .background(.material(MaterialSheetMetrics.container(kind: .centred)))
                })
            },
            Shot("snackbar-undo") { AnyView(SnackbarStage(page: page(), show: { $0.offerUndo("Deleted Coding", undo: {}) })) },
            Shot("snackbar-plain") { AnyView(SnackbarStage(page: page(), show: { $0.show("Backed up to Google Drive", symbol: "arrow.down.doc") })) },
            Shot("snackbar-action") { AnyView(SnackbarStage(page: page(), show: { $0.show("Backed up to Google Drive", symbol: "arrow.down.doc", actionTitle: "Show", action: {}) })) },
            Shot("snackbar-long-text") {
                AnyView(SnackbarStage(page: page(), show: {
                    $0.offerUndo("Removed 3 apps from Presenting with a really long workspace name that keeps going past a line", symbol: "trash", undo: {})
                }))
            },
            Shot("snackbar-undo-high", highContrast: true) { AnyView(SnackbarStage(page: page(), show: { $0.offerUndo("Deleted Coding", undo: {}) })) },
        ]
    }

    /// Writes every picture, light and dark. Returns the process exit status.
    @MainActor static func run(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        var failures = 0
        for shot in shots {
            for dark in [false, true] {
                let variant = MaterialSnapshot.Variant(dark: dark, contrast: shot.highContrast ? .high : .standard, width: pageSize.width, height: pageSize.height,
                                                       largestText: shot.largestText)
                let url = folder.appendingPathComponent("\(shot.name)-\(variant.suffix).png")
                if MaterialSnapshot.write(shot.view(), variant: variant, sheet: true, to: url) { print(url.path) } else { failures += 1 }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    // MARK: Stand-ins

    /// 14 changed keys, then a note, then the long warning: the longest message a dialog has.
    static let longMirrorMessage: String = {
        let lines = (1...14).map { "Layer \($0 % 2 + 2), row \($0) column 2: \($0 % 2 == 0 ? "Win" : "Opt") to \($0 % 2 == 0 ? "\u{2325} Opt" : "Win")" }
        return "24 keys on the Windows layers will change. A backup is saved first and one Undo takes the whole copy back. Keys that only exist on one system are left alone.\n\n"
            + lines.joined(separator: "\n") + "\n\u{2026}and 10 more.\n\nThe two sets differ in more than the modifier keys (macros, the function row and so on), and this copy replaces all of it."
    }()

    /// A made-up photo for the crop sheet (a grey gradient with a mouse-like shape), so no file is read.
    @MainActor static var samplePhoto: Data {
        let size = NSSize(width: 640, height: 420)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 0.78, alpha: 1)])?.draw(in: rect, angle: 90)
            NSColor(white: 0.25, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 230, y: 70, width: 180, height: 290), xRadius: 80, yRadius: 80).fill()
            NSColor(white: 0.5, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(x: 318, y: 250, width: 4, height: 100)).fill()
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return Data() }
        return png
    }

    /// The settings page the dialog came from (Home, as the existing pictures draw it).
    private struct PageBehind: View {
        var body: some View {
            SettingsContentRoot(store: SettingsStore(config: .default), nav: SettingsNavigation(), actions: MaterialSnapshot.inertActions)
                .frame(width: MaterialDialogSnapshots.pageSize.width, height: MaterialDialogSnapshots.pageSize.height)
                .allowsHitTesting(false)
        }
    }

    /// A native sheet, approximated: the page, a faint dim, and the sheet hanging from the top with 26 point corners and a shadow.
    private struct NativeSheetStage<Sheet: View>: View {
        let page: AnyView
        @ViewBuilder let sheet: () -> Sheet
        @Environment(\.material) private var material

        var body: some View {
            ZStack(alignment: .top) {
                page
                material.color(MaterialScrimMetrics.role).opacity(0.14)
                sheet()
                    .fixedSize()                    // a native sheet is as big as its content wants, not as big as the window
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .shadow(color: material.color(.shadow).opacity(0.30), radius: 24, y: 8)
                    .padding(.top, 20)
            }
            .frame(width: MaterialDialogSnapshots.pageSize.width, height: MaterialDialogSnapshots.pageSize.height)
        }
    }

    /// An alert panel: its own window in the middle of the screen over a page, drawing its own shape and shadow.
    private struct AlertStage<Alert: View>: View {
        let page: AnyView
        @ViewBuilder let alert: () -> Alert

        var body: some View {
            ZStack {
                page
                alert()
            }
            .frame(width: MaterialDialogSnapshots.pageSize.width, height: MaterialDialogSnapshots.pageSize.height)
        }
    }

    /// The page with the real toast centre's snackbar over it: the message goes in through `ToastCenter` (the call every page makes), is queued by a
    /// `MaterialSnackbarCenter`, and is drawn by `materialSnackbarHost`.
    private struct SnackbarStage: View {
        let page: AnyView
        @StateObject private var center = MaterialSnackbarCenter()
        let show: (ToastCenter) -> Void

        init(page: AnyView, show: @escaping (ToastCenter) -> Void) { self.page = page; self.show = show }

        var body: some View {
            page
                .frame(width: MaterialDialogSnapshots.pageSize.width, height: MaterialDialogSnapshots.pageSize.height)
                .materialSnackbarHost(center)
                .onAppear {
                    center.announce = { _ in }              // a picture says nothing aloud
                    show(ToastCenter(snackbars: center))
                }
        }
    }

    /// Something to put in a sheet with a long title: a paragraph, a field and long rows, to see wrapping and truncation.
    private struct LongTextSheetBody: View {
        @State private var text = "A very long name for a workspace that keeps going"

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("These windows are open now and not in the workspace. Tick the ones to add; each is saved with its display and where it is now. What is already in the workspace is not touched, and a long explanation like this one has to wrap inside the sheet rather than run off the edge.")
                    .perchFont(.callout).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
                MaterialTextField(text: $text, label: "Name", style: .outlined)
                ForEach(["Safari: Perch docs and a title that is far too long to fit on one line of this sheet", "Notes: Shopping list", "Terminal: zsh"], id: \.self) { row in
                    Toggle(row, isOn: .constant(true)).toggleStyle(.checkbox).lineLimit(1)
                }
                HStack {
                    Spacer()
                    MaterialButton(title: "Cancel", style: .text) {}
                    MaterialButton(title: "Add 3 apps", style: .filled) {}
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
            .frame(width: 520)
        }
    }
}
