import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

/// What the person sets a mouse up with: its name, a photo, and names for its buttons. It starts from
/// what USB told Perch (or what is already saved) and writes nothing until Save.
struct MouseSetupSheet: View {
    @ObservedObject var store: SettingsStore
    /// A mouse that has just been found, or nil when editing one that is already registered.
    let detected: DetectedMouse?
    /// The registered mouse being edited (nil for a new one).
    let editing: DeviceKind?
    let done: () -> Void

    @State private var name = ""
    @State private var buttonNames: [String] = []
    @State private var buttons = 3
    @State private var photo: Data?
    @State private var existingPhoto: String?
    @State private var loaded = false
    @State private var fromLookup = false
    @State private var cropping: Data?
    @State private var lookingUp = false
    @State private var lookupError: String?
    @State private var proposal: MouseLookupResult?
    @State private var method = MouseLookupClient.availableMethod()
    @State private var showKeyField = false
    @State private var keyField = ""

    /// The heading of the sheet it is shown in (`materialNativeSheet`).
    static func title(editing: DeviceKind?) -> String { editing.map { "Edit \($0.title)" } ?? "Set up this mouse" }

    private var kind: DeviceKind { editing ?? detected!.kind }
    private var maker: String { editing?.traits?.maker ?? detected?.maker ?? "" }
    private var detectedButtonCount: Int { editing?.traits?.buttonCount ?? detected?.buttonCount ?? 3 }
    private var source: String { editing?.traits?.source ?? "USB" }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    MaterialSettingsSection(editing == nil ? "New mouse" : "Mouse details",
                                            footer: "Perch read this from the mouse itself (\(source)). If the button count is wrong, fix it here. Rename it however you like.") {
                        MaterialListBlock { MaterialTextField(text: $name, label: "Name", style: .outlined) }
                        MaterialValueItem(title: "Made by", value: maker.isEmpty ? "Unknown" : maker)
                        MaterialValueItem(title: "USB ID", value: String(format: "%04X:%04X", vendor, product))
                        // The count and a named minus and plus (each its own Tab stop, as on the keyboard pages), not one stepper stop the tree shows unnamed.
                        MaterialListItem(headline: "Buttons", leading: { EmptyView() }, trailing: {
                            HStack(spacing: 8) {
                                Text("\(buttons)").monospacedDigit().foregroundStyle(.material(.onSurface))
                                KeyboardNumberSteps(label: "buttons", value: buttons, range: 2...16) { buttons = $0 }
                            }
                        })
                    }
                    .onChange(of: buttons) { _, n in
                        if buttonNames.count < n { buttonNames += Array(repeating: "", count: n - buttonNames.count) }
                        else if buttonNames.count > n { buttonNames.removeLast(buttonNames.count - n) }
                    }

                    MaterialSettingsSection("Find it online", footer: footerText) {
                        MaterialListBlock(spacing: 10) {
                            if method != .none {
                                HStack(spacing: 8) {
                                    MaterialButton(title: lookingUp ? "Searching…" : "Look This Up Online", systemImage: "magnifyingglass", style: .tonal) { Task { await lookUp() } }
                                        .disabled(lookingUp || name.trimmingCharacters(in: .whitespaces).isEmpty)
                                    if lookingUp { MaterialCircularProgress().frame(width: 24, height: 24) }
                                    Spacer()
                                    if method == .apiKey {
                                        MaterialButton(title: "Remove Key", style: .text, isDestructive: true) { APIKeyStore.remove(); method = MouseLookupClient.availableMethod() }
                                    }
                                }
                            } else {
                                MaterialRowNote(text: "Claude Code isn't installed on this Mac, so there's no sign-in to use.")
                            }
                            if method != .apiKey, !showKeyField {
                                MaterialButton(title: method == .none ? "Use an API key instead…" : "Use an API key as a fallback…", style: .text) { showKeyField = true }
                            }
                            if showKeyField || (method == .none && !keyField.isEmpty) {
                                SecureField("Anthropic API key", text: $keyField).textFieldStyle(.roundedBorder)
                                MaterialButton(title: "Save Key to Keychain", systemImage: "key", style: .tonal) {
                                    if APIKeyStore.save(keyField) { keyField = ""; showKeyField = false; method = MouseLookupClient.availableMethod() }
                                }
                                .disabled(keyField.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if let lookupError { MaterialRowNote(text: lookupError, warning: true) }
                        }
                    }

                    MaterialSettingsSection("Photo", footer: "Drop an image here, choose a file, or paste one. Without a photo Perch draws a generic mouse.") {
                        MaterialListBlock {
                            HStack(alignment: .center, spacing: 16) {
                                photoPreview.frame(width: 120, height: 100)
                                    .background(.material(.surfaceContainerLowest), in: RoundedRectangle(cornerRadius: MaterialCorner.medium.radius(forHeight: 0), style: .continuous))
                                VStack(alignment: .leading, spacing: 8) {
                                    MaterialButton(title: "Choose a Photo…", systemImage: "photo", style: .tonal, action: choosePhoto)
                                    MaterialButton(title: "Paste from Clipboard", systemImage: "doc.on.clipboard", style: .text, action: pastePhoto)
                                        .disabled(NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil) == false)
                                    if photo != nil || existingPhoto != nil {
                                        MaterialButton(title: "Crop Photo…", systemImage: "crop", style: .text) { cropping = currentPhotoData() }
                                        MaterialButton(title: "Remove Photo", systemImage: "trash", style: .text, isDestructive: true) { photo = nil; existingPhoto = nil }
                                    }
                                }
                                Spacer()
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let url = urls.first, let data = try? Data(contentsOf: url) else { return false }
                            photo = PhotoPrep.prepared(data, mainViewOnly: false); return true
                        }
                    }

                    MaterialSettingsSection("Button names", footer: "Buttons are numbered the way the mouse reports them: 1 left, 2 right, 3 middle, then the side buttons. Leave one blank to use the usual name.") {
                        MaterialListBlock(spacing: 10) {
                            ForEach(buttonNames.indices, id: \.self) { i in
                                MaterialTextField(text: $buttonNames[i], label: "Button \(i + 1)", style: .outlined, placeholder: defaultName(i + 1))
                            }
                        }
                    }
                }
                .padding(20)
            }

            HStack {
                MaterialButton(title: "Cancel", style: .text, action: done)
                Spacer()
                MaterialButton(title: editing == nil ? "Add This Mouse" : "Save", style: .filled) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
            .background(.material(.surfaceContainerLow))
        }
        .frame(width: 520, height: 580)       // the sheet around it adds the 64 point title row
        .onAppear(perform: load)
        .materialNativeSheet(isPresented: Binding(get: { cropping != nil }, set: { if !$0 { cropping = nil } }), title: "Drag a box around the mouse") {
            if let data = cropping {
                PhotoCropSheet(data: data) { result in
                    if let result { photo = result; existingPhoto = nil }
                    cropping = nil
                }
            }
        }
        .materialNativeSheet(item: Binding(get: { proposal.map(ProposalBox.init) }, set: { proposal = $0?.result }), title: { _ in "What the lookup found" }) { box in
            MouseLookupApproval(result: box.result, apply: { newName, newPhoto, newButtons in
                if let newName { name = newName }
                if let newPhoto { photo = newPhoto }
                if let newButtons {
                    buttonNames = (0..<buttons).map { $0 < newButtons.count ? newButtons[$0] : "" }
                }
                fromLookup = true
                proposal = nil
            }, cancel: { proposal = nil })
        }
    }

    private struct ProposalBox: Identifiable {
        let result: MouseLookupResult
        var id: String { result.name + result.summary }
    }

    private func lookUp() async {
        lookingUp = true; lookupError = nil
        defer { lookingUp = false }
        let request = MouseLookupRequest(maker: maker, name: name, vendorID: vendor, productID: product, buttonCount: buttons)
        do {
            proposal = try await MouseLookupClient.lookup(request)
        } catch let error as MouseLookupError {
            switch error {
            case .apiError(let message): lookupError = "The lookup service said: \(message)"
            default: lookupError = "Claude's answer couldn't be read. Try again, or fill the details in by hand."
            }
        } catch {
            lookupError = error.localizedDescription
        }
    }

    private var footerText: String {
        let sends = "Perch sends only the maker, product name, USB ID and button count, then shows you what it found to approve."
        switch method {
        case .claudeCode: return "Optional. Uses the Claude Code you're already signed in to (\(MouseLookupClient.model), web search only, run from an empty folder), so it counts toward your Claude plan. \(sends)"
        case .apiKey: return "Optional. Uses your Anthropic API key from the Keychain (\(MouseLookupClient.model) with web search). \(sends)"
        case .none: return "Optional. \(sends)"
        }
    }

    private var vendor: Int { editing?.traits?.vendorID ?? detected?.vendorID ?? 0 }
    private var product: Int { editing?.traits?.productID ?? detected?.productID ?? 0 }

    private func defaultName(_ n: Int) -> String {
        DeviceTraits(name: "", vendorID: 0, productID: 0).buttonName(n)
    }

    @ViewBuilder private var photoPreview: some View {
        if let photo, let image = NSImage(data: photo) {
            Image(nsImage: image).resizable().scaledToFit()
        } else if let existingPhoto, let image = NSImage(contentsOf: DeviceRegistryStore.artURL(for: existingPhoto)) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "computermouse").font(.system(size: 44)).foregroundStyle(.material(.onSurfaceVariant))
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let t = editing?.traits
        name = t?.name ?? detected?.name ?? ""
        existingPhoto = t?.photo
        let saved = t?.buttonNames ?? []
        buttons = detectedButtonCount
        buttonNames = (0..<buttons).map { $0 < saved.count ? saved[$0] : "" }
    }

    /// The photo as it is now (the one just chosen, or the saved one).
    private func currentPhotoData() -> Data? {
        if let photo { return photo }
        if let existingPhoto { return try? Data(contentsOf: DeviceRegistryStore.artURL(for: existingPhoto)) }
        return nil
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) { photo = PhotoPrep.prepared(data, mainViewOnly: false) }
    }

    private func pastePhoto() {
        if let image = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
           let tiff = image.tiffRepresentation { photo = PhotoPrep.prepared(tiff, mainViewOnly: false) }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let target: DeviceKind
        if let editing { target = editing } else { target = store.register(detected!, name: trimmed) }
        let oldPhoto = target.traits?.photo
        var newPhoto = existingPhoto
        if let photo, let stored = DeviceRegistryStore.storePhoto(photo, for: target) { newPhoto = stored }
        let names = buttonNames.map { $0.trimmingCharacters(in: .whitespaces) }
        store.update(target) {
            $0.name = trimmed
            $0.buttonCount = buttons
            if fromLookup { $0.source = "online lookup (approved)" }
            $0.photo = newPhoto
            $0.buttonNames = names.contains(where: { !$0.isEmpty }) ? names : []
        }
        if oldPhoto != newPhoto { DeviceRegistryStore.removePhoto(named: oldPhoto) }
        done()
    }
}
