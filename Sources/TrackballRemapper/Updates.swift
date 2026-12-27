import AppKit
import CryptoKit
import RemapperCore

/// "Check for Updates": asks GitHub only when the user does. It downloads the disk image of a newer release, checks it against the
/// release's SHA-256 list and opens it; the user drags Perch across as usual.
@MainActor
enum Updates {
    private static let api = URL(string: "https://api.github.com/repos/paul-omalley/perch/releases?per_page=100")!
    private static var busy = false

    static func check() {
        guard !busy else { say("Perch is already checking for updates.", "It will tell you when it is done."); return }
        busy = true
        Task {
            defer { busy = false }
            do { try await run() } catch { say("Perch could not check for updates.", error.localizedDescription) }
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("Perch", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func run() async throws {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard let latest = UpdateCheck.latestMac(try await fetch(api)), UpdateCheck.isNewer(latest.version, than: current) else {
            say("No newer version is published.", "You have Perch \(current).")
            return
        }
        let name = "Perch-\(latest.version).dmg"
        guard let image = latest.assets[name], let sums = latest.assets["Perch-\(latest.version).sha256"] else {
            say("Perch \(latest.version) is available.", "Its download or checksum is missing, so get it from the releases page on GitHub.")
            return
        }
        guard await ask("Perch \(latest.version) is available.", "You have \(current). Download it?") else { return }
        say("Downloading Perch \(latest.version)…", "You can close this; Perch will tell you when it is ready.")
        let listing = String(decoding: try await fetch(sums), as: UTF8.self)
        let data = try await fetch(image)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard UpdateCheck.sha256(of: name, in: listing) == hash else {
            say("The download did not match its checksum.", "Nothing was saved. Try again later.")
            return
        }
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let file = folder.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        say("Perch \(latest.version) is downloaded.", "Quit Perch, then drag the new copy over the old one in the window that opens.")
        NSWorkspace.shared.open(file)
    }

    /// The dialog on show: it only lives while something holds it.
    private static var dialog: MaterialAlertSession?

    private static func say(_ title: String, _ text: String) {
        dialog?.end(false)
        dialog = MaterialAlert.present(.notice(title, message: text)) { _ in }
    }

    /// Waits for the answer without holding up the main thread.
    private static func ask(_ title: String, _ text: String) async -> Bool {
        dialog?.end(false)
        return await withCheckedContinuation { answer in
            dialog = MaterialAlert.present(.confirmation(title, message: text, confirmTitle: "Download", onConfirm: {})) { answer.resume(returning: $0) }
        }
    }
}
