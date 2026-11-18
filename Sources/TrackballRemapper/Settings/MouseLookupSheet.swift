import AppKit
import RemapperCore
import SwiftUI

/// What the online lookup proposed, for the person to accept or reject piece by piece. Nothing is
/// applied until they press Use These, and even then it only fills in the set-up form.
struct MouseLookupApproval: View {
    let result: MouseLookupResult
    let apply: (_ name: String?, _ photo: Data?, _ buttonNames: [String]?) -> Void
    let cancel: () -> Void

    @State private var useName: Bool
    @State private var useButtons: Bool
    @State private var chosenImage: URL?
    @State private var thumbnails: [URL: Data] = [:]
    @State private var failed: Set<URL> = []
    @State private var reports: [URL: PhotoReport] = [:]
    @State private var mainViewOnly: [URL: Bool] = [:]

    init(result: MouseLookupResult, apply: @escaping (String?, Data?, [String]?) -> Void, cancel: @escaping () -> Void) {
        self.result = result; self.apply = apply; self.cancel = cancel
        _useName = State(initialValue: !result.name.isEmpty && result.confidence != "low")
        _useButtons = State(initialValue: result.buttonNames.contains { !$0.isEmpty } && result.confidence != "low")
        _chosenImage = State(initialValue: nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Confidence", value: result.confidence.capitalized)
                    if !result.summary.isEmpty { Text(result.summary).foregroundStyle(.perchSecondary) }
                    if result.confidence == "low" {
                        Label("Claude isn't sure which product this is. Check carefully before using any of it.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Found online")
                } footer: {
                    Text("This came from a web search, so it can be wrong. Nothing is kept until you tick it and press Use These.")
                }

                Section("Name") {
                    if result.name.isEmpty {
                        Text("No name found").foregroundStyle(.perchSecondary)
                    } else {
                        Toggle(isOn: $useName) {
                            VStack(alignment: .leading) {
                                Text(result.name)
                                if !result.maker.isEmpty { Text("by \(result.maker)").perchFont(.caption).foregroundStyle(.perchSecondary) }
                            }
                        }
                    }
                }

                Section {
                    if result.images.isEmpty {
                        Text("No photos found").foregroundStyle(.perchSecondary)
                    } else {
                        ForEach(orderedImages, id: \.url) { image in
                            HStack(spacing: 12) {
                                Button { chosenImage = (chosenImage == image.url) ? nil : image.url } label: {
                                    Image(systemName: chosenImage == image.url ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(chosenImage == image.url ? Color.material(PerchRoles.accent) : .perchSecondary)
                                }
                                .perchPress(radius: 8, scale: false)
                                .disabled(thumbnails[image.url] == nil)
                                thumbnail(for: image.url).frame(width: 110, height: 80)
                                VStack(alignment: .leading, spacing: 2) {
                                    if let report = reports[image.url] {
                                        if report.looksLikeOneMouse {
                                            Label("One mouse", systemImage: "checkmark.circle").perchFont(.caption).foregroundStyle(.green)
                                        } else if report.significantCount > 1 {
                                            Label("Shows \(report.significantCount) views", systemImage: "square.on.square")
                                                .perchFont(.caption).foregroundStyle(.orange)
                                            if chosenImage == image.url {
                                                Toggle("Use only the biggest view", isOn: Binding(
                                                    get: { mainViewOnly[image.url] ?? true },
                                                    set: { mainViewOnly[image.url] = $0 }))
                                                    .perchFont(.caption)
                                            }
                                        }
                                    }
                                    if !image.note.isEmpty { Text(image.note).perchFont(.caption) }
                                    Text(image.page?.host ?? image.url.host ?? "").perchFont(.caption).foregroundStyle(.perchSecondary)
                                    if let page = image.page { Link("Open source page", destination: page).perchFont(.caption) }
                                }
                                Spacer()
                            }
                            .task { await load(image.url) }
                        }
                    }
                } header: {
                    Text("Photo (pick one)")
                } footer: {
                    Text("Previews are held in memory. A photo is only saved if you pick it and then add the mouse.")
                }

                Section("Button names") {
                    if !result.buttonNames.contains(where: { !$0.isEmpty }) {
                        Text("No button names found").foregroundStyle(.perchSecondary)
                    } else {
                        Toggle("Use these names", isOn: $useButtons)
                        ForEach(result.buttonNames.indices, id: \.self) { i in
                            if !result.buttonNames[i].isEmpty {
                                LabeledContent("Button \(i + 1)", value: result.buttonNames[i])
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                MaterialButton(title: "Cancel", style: .text, action: cancel)
                Spacer()
                MaterialButton(title: "Use These", style: .filled) {
                    apply(useName ? result.name : nil, preparedPhoto(), useButtons ? result.buttonNames : nil)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 620)       // the sheet around it adds the 64 point title row
    }

    @ViewBuilder private func thumbnail(for url: URL) -> some View {
        if let data = thumbnails[url], let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit()
        } else if failed.contains(url) {
            Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.perchSecondary)
        } else {
            ProgressView()
        }
    }

    /// Photos that show one mouse first, then ones with several views; ones that have not loaded stay last.
    private var orderedImages: [MouseLookupResult.Image] {
        func rank(_ image: MouseLookupResult.Image) -> Int {
            if failed.contains(image.url) { return 3 }
            guard let report = reports[image.url] else { return 2 }
            return report.looksLikeOneMouse ? 0 : 1
        }
        return result.images.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// The chosen photo with its margins trimmed, or cut to its biggest view if it shows several.
    private func preparedPhoto() -> Data? {
        guard let url = chosenImage, let data = thumbnails[url] else { return nil }
        let several = (reports[url]?.significantCount ?? 1) > 1
        return PhotoPrep.prepared(data, mainViewOnly: several && (mainViewOnly[url] ?? true))
    }

    private func load(_ url: URL) async {
        do {
            let data = try await MouseLookupClient.fetchImage(url)
            thumbnails[url] = data
            let report = await Task.detached { PhotoPrep.cgImage(data).map { PhotoAnalysis.analyze($0) } }.value
            if let report { reports[url] = report }
        } catch {
            failed.insert(url)
        }
    }
}
