import Foundation
import Testing
@testable import RemapperCore

/// A WebDAV server in memory, with real conditional-write rules.
final class FakeDAV: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var files: [String: Data] = [:]
    var etags: [String: Int] = [:]
    var folderExists = true
    var honoursPreconditions = true
    var password = "secret"
    var beforePut: (() -> Void)?             // runs once, just before the next PUT is handled: another Mac writing in between
    var beforeCheck: (() -> Void)?           // the same, but just before the next PROPFIND of the file
    var log: [String] = []
    private var counter = 0

    private func etag(_ n: Int) -> String { "\"v\(n)\"" }

    func perform(_ request: URLRequest) async throws -> HTTPResult {
        let hook: (() -> Void)? = lock.withLock {
            if request.httpMethod == "PUT", let h = beforePut { beforePut = nil; return h }
            if request.httpMethod == "PROPFIND", request.url?.lastPathComponent == "state.json", let h = beforeCheck { beforeCheck = nil; return h }
            return nil
        }
        hook?()
        return lock.withLock { handle(request) }
    }

    private func handle(_ r: URLRequest) -> HTTPResult {
        let method = r.httpMethod ?? "GET", path = r.url?.lastPathComponent ?? ""
        let isFolder = path == "perch-sync" || path.isEmpty
        let expected = "Basic " + Data("paul:\(password)".utf8).base64EncodedString()
        guard r.value(forHTTPHeaderField: "Authorization") == expected else { log.append("\(method) \(path) -> 401"); return HTTPResult(status: 401) }
        func done(_ status: Int, _ headers: [String: String] = [:], _ body: Data = Data()) -> HTTPResult { log.append("\(method) \(path) -> \(status)"); return HTTPResult(status: status, headers: headers, body: body) }
        switch method {
        case "PROPFIND":
            if isFolder { return folderExists ? done(207) : done(404) }
            guard let n = etags[path] else { return done(404) }
            return done(207, [:], Data("<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:getetag>\(etag(n))</d:getetag></d:prop></d:propstat></d:response></d:multistatus>".utf8))
        case "MKCOL": folderExists = true; return done(201)
        case "GET":
            guard let data = files[path], let n = etags[path] else { return done(404) }
            if r.value(forHTTPHeaderField: "If-None-Match") == etag(n) { return done(304) }
            return done(200, ["etag": etag(n)], data)
        case "PUT":
            if !folderExists { return done(409) }
            let current = etags[path].map(etag)
            if honoursPreconditions {
                if let m = r.value(forHTTPHeaderField: "If-Match"), m != current { return done(412) }
                if r.value(forHTTPHeaderField: "If-None-Match") == "*", current != nil { return done(412) }
            }
            counter += 1; files[path] = r.httpBody ?? Data(); etags[path] = counter
            return done(current == nil ? 201 : 204, ["etag": etag(counter)])
        case "DELETE": files[path] = nil; etags[path] = nil; return done(204)
        default: return done(405)
        }
    }

    /// Another Mac writes the file directly.
    func overwrite(_ document: SyncDocument) {
        lock.withLock { counter += 1; files["state.json"] = try! SyncDocument.encoder().encode(document); etags["state.json"] = counter }
    }
    var current: SyncDocument? { files["state.json"].flatMap { try? SyncDocument.decoder().decode(SyncDocument.self, from: $0) } }
}

@Suite("Sync")
struct SyncTests {
    private let folder = URL(string: "https://sync.example.com/perch-sync")!
    private func v(_ s: String) -> JSONValue { .string(s) }

    private func engine(_ dav: FakeDAV, host: String, conditional: Bool = true) throws -> SyncEngine {
        let client = try WebDAVClient(config: WebDAVConfig(folder: folder, username: "paul", password: "secret"), transport: dav)
        return SyncEngine(client: client, hostID: host, hostName: "Mac \(host)", conditionalWrites: conditional)
    }

    // MARK: Merge

    @Test func anItemChangedOnOneSideTakesThatSide() {
        let base: [String: JSONValue] = ["a": v("1"), "b": v("1"), "c": v("1")]
        let result = SyncMerge.merge(base: base, local: ["a": v("2"), "b": v("1"), "c": v("1")], remote: ["a": v("1"), "b": v("3"), "c": v("1")])
        #expect(result.merged == ["a": v("2"), "b": v("3"), "c": v("1")])
        #expect(result.fromLocal == ["a"] && result.fromRemote == ["b"] && result.conflicts.isEmpty)
    }

    @Test func aDeletionIsAChangeAndTravels() {
        let base: [String: JSONValue] = ["a": v("1"), "b": v("1")]
        let result = SyncMerge.merge(base: base, local: ["b": v("1")], remote: base)                       // deleted here
        #expect(result.merged == ["b": v("1")] && result.fromLocal == ["a"])
        let other = SyncMerge.merge(base: base, local: base, remote: ["a": v("1")])                        // deleted there
        #expect(other.merged == ["a": v("1")] && other.fromRemote == ["b"])
    }

    @Test func bothSidesChangingTheSameItemDifferentlyIsAConflictNotAGuess() {
        let result = SyncMerge.merge(base: ["a": v("1")], local: ["a": v("2")], remote: ["a": v("3")])
        #expect(result.conflicts == [SyncConflict(key: "a", local: v("2"), remote: v("3"))])
        #expect(result.merged["a"] == v("2"))                                                              // kept as it is here until chosen
        #expect(SyncMerge.merge(base: ["a": v("1")], local: ["a": v("2")], remote: ["a": v("3")], resolutions: ["a": .theirs]).merged["a"] == v("3"))
        #expect(SyncMerge.merge(base: ["a": v("1")], local: ["a": v("2")], remote: ["a": v("3")], resolutions: ["a": .mine]).merged["a"] == v("2"))
        #expect(SyncMerge.merge(base: ["a": v("1")], local: ["a": v("2")], remote: ["a": v("2")]).conflicts.isEmpty)       // the same change on both sides
        // A change on one side and a deletion on the other is a conflict too.
        #expect(SyncMerge.merge(base: ["a": v("1")], local: ["a": v("2")], remote: [:]).conflicts.count == 1)
    }

    // MARK: Items

    @Test func settingsBecomeItemsAndComeBack() throws {
        var config = AppConfig(bindings: [])
        config.deviceSettings["istPro"] = DeviceSettings(dpi: 1200)
        config.profiles = [BindingProfile(device: .istPro, app: "com.apple.Safari", appName: "Safari", bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.none))])]
        let traits = DeviceTraits(name: "IST Pro", vendorID: 1, productID: 2, photo: "x.png")
        let items = SyncItems.items(config: config, registry: ["istPro": traits], keyboards: [:])
        #expect(items["device/istPro/settings"] != nil && items["profile/istPro/com.apple.Safari"] != nil)
        let named = try items["registry/istPro"]?.decoded(RegistryItem.self)
        #expect(named?.name == "IST Pro")
        let text = String(decoding: try JSONEncoder().encode(items["registry/istPro"]), as: UTF8.self)
        #expect(!text.contains("photo") && !text.contains("x.png") && !text.contains("vendorID"))         // only the naming travels; photos stay on their own Mac
        var other = AppConfig(bindings: [])
        other.deviceSettings["huge"] = DeviceSettings(dpi: 500)                                              // not on the synced side: removed
        SyncItems.apply(items, to: &other)
        #expect(other.deviceSettings == config.deviceSettings && other.profiles == config.profiles)
        #expect(SyncItems.registry(from: items)["istPro"]?.name == "IST Pro")
    }

    @Test func aKeyboardTravelsWithoutItsMacros() throws {
        let state = KeyboardState(vendorID: 0x3434, productID: 0x08D0, protocolVersion: 12, layers: 1, rows: 1, cols: 2, codes: [4, 5], macroCount: 1, macros: Data("secret password".utf8))
        let item = KeyboardSyncState(name: "Q13", state: state)
        let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        #expect(!json.contains("macros") && !json.contains("secret"))
        let items = SyncItems.items(config: AppConfig(bindings: []), registry: [:], keyboards: ["kbd-3434-08d0": item])
        #expect(SyncItems.keyboards(from: items)["kbd-3434-08d0"]?.codes == [4, 5])
        #expect(SyncItems.keyboards(from: items)["kbd-3434-08d0"]?.state().macros == nil)
    }

    // MARK: Talking to a server

    @Test func onlyHTTPSOrThisMacIsAccepted() {
        #expect(throws: WebDAVError.insecure) { try WebDAVClient(config: WebDAVConfig(folder: URL(string: "http://sync.example.com/x")!, username: "a", password: "b")) }
        #expect(throws: WebDAVError.badAddress) { try WebDAVClient(config: WebDAVConfig(folder: URL(string: "not a url")!, username: "a", password: "b")) }
        #expect((try? WebDAVClient(config: WebDAVConfig(folder: URL(string: "http://127.0.0.1:8080/x")!, username: "a", password: "b"))) != nil)
        #expect(WebDAVConfig.parseHeaders("CF-Access-Client-Id: abc\n\nbad line\nX-Other:  two ") == ["CF-Access-Client-Id": "abc", "X-Other": "two"])
    }

    @Test func testingTheConnectionProvesReadWriteAndSafeOverwrites() async throws {
        let dav = FakeDAV()
        let client = try WebDAVClient(config: WebDAVConfig(folder: folder, username: "paul", password: "secret"), transport: dav)
        let report = await client.test(createFolder: true)
        #expect(report.ok && report.supportsConditionalWrites)
        #expect(dav.files.isEmpty)                                                                        // it left nothing behind
        #expect(!report.diagnostics.contains("secret"))                                                   // and never prints the password
        dav.honoursPreconditions = false
        let weak = await client.test(createFolder: true)
        #expect(weak.ok && !weak.supportsConditionalWrites && weak.summary.contains("double-check"))
        dav.password = "different"
        let wrong = await client.test(createFolder: true)
        #expect(!wrong.ok && wrong.summary == WebDAVError.unauthorized.localizedDescription)
        let missing = FakeDAV(); missing.folderExists = false
        let noCreate = await (try WebDAVClient(config: WebDAVConfig(folder: folder, username: "paul", password: "secret"), transport: missing)).test(createFolder: false)
        #expect(!noCreate.ok && noCreate.folderWasMissing)
    }

    // MARK: The engine

    @Test func theFirstMacCreatesTheCopyAndLaterSyncsCostAlmostNothing() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A")
        let items: [String: JSONValue] = ["x": v("1")]
        let first = try await a.sync(local: items, base: nil)
        #expect(first.kind == .created && dav.current?.values == items)
        let second = try await a.sync(local: items, base: first.base)
        #expect(second.kind == .upToDate)
        #expect(dav.log.last == "GET state.json -> 304")                                                  // an unchanged copy is not downloaded again
    }

    @Test func aSecondMacMustChooseBeforeAnythingIsWritten() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        _ = try await a.sync(local: ["x": v("1")], base: nil)
        let revision = dav.current?.revision
        let result = try await b.sync(local: ["y": v("B")], base: nil)
        guard case .needsChoice(let local, let remote) = result.kind else { Issue.record("expected a choice"); return }
        #expect(local == 1 && remote.items == 1 && remote.writerName == "Mac A")
        #expect(dav.current?.revision == revision && dav.current?.values == ["x": v("1")])                  // nothing was pushed
        let merged = try await b.sync(local: ["y": v("B")], base: nil, choice: .merge)
        #expect(merged.kind == .merged && merged.items == ["x": v("1"), "y": v("B")])
        #expect(dav.current?.values == ["x": v("1"), "y": v("B")])
        let adopt = try await engine(dav, host: "C").sync(local: ["z": v("C")], base: nil, choice: .useSyncedCopy)
        #expect(adopt.kind == .pulled && adopt.items == ["x": v("1"), "y": v("B")])
        #expect(dav.current?.values["z"] == nil)
    }

    @Test func twoMacsChangingDifferentThingsBothKeepTheirChanges() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        let start: [String: JSONValue] = ["one": v("1"), "two": v("1")]
        let aBase = try await a.sync(local: start, base: nil).base
        let bBase = try await b.sync(local: start, base: nil, choice: .merge).base
        let aPush = try await a.sync(local: ["one": v("A"), "two": v("1")], base: aBase)
        #expect(aPush.kind == .pushed)
        let bMerge = try await b.sync(local: ["one": v("1"), "two": v("B")], base: bBase)
        #expect(bMerge.kind == .merged && bMerge.items == ["one": v("A"), "two": v("B")] && bMerge.fromRemote == ["one"])
        let aPull = try await a.sync(local: aPush.items, base: aPush.base)
        #expect(aPull.kind == .pulled && aPull.items == ["one": v("A"), "two": v("B")])
    }

    @Test func aRealConflictSendsNothingUntilYouChoose() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        let aBase = try await a.sync(local: ["k": v("0")], base: nil).base
        let bBase = try await b.sync(local: ["k": v("0")], base: nil, choice: .merge).base
        _ = try await a.sync(local: ["k": v("A")], base: aBase)
        let revision = dav.current?.revision
        let clash = try await b.sync(local: ["k": v("B")], base: bBase)
        guard case .conflicts(let list) = clash.kind else { Issue.record("expected a conflict"); return }
        #expect(list.count == 1 && list[0].local == v("B") && list[0].remote == v("A"))
        #expect(dav.current?.revision == revision && dav.current?.values["k"] == v("A"))
        let chosen = try await b.sync(local: ["k": v("B")], base: bBase, resolutions: ["k": .mine])
        #expect(chosen.kind == .pushed && dav.current?.values["k"] == v("B"))
    }

    @Test func aWriteRacingAnotherMacIsRetriedAndNothingIsLost() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        let aBase = try await a.sync(local: ["one": v("1"), "two": v("1")], base: nil).base
        let bBase = try await b.sync(local: ["one": v("1"), "two": v("1")], base: nil, choice: .merge).base
        // B reads, then A writes before B's write lands.
        dav.beforePut = {
            var doc = dav.current!
            doc.items["one"] = .init(value: .string("A"), modifiedAt: Date(), writerID: "A"); doc.revision += 1
            dav.overwrite(doc)
        }
        let result = try await b.sync(local: ["one": v("1"), "two": v("B")], base: bBase)
        #expect(result.items == ["one": v("A"), "two": v("B")])
        #expect(dav.current?.values == ["one": v("A"), "two": v("B")])                                       // neither side lost its change
        _ = aBase
    }

    @Test func aServerThatCannotRefuseAStaleWriteIsCheckedJustBefore() async throws {
        let dav = FakeDAV(); dav.honoursPreconditions = false
        let a = try engine(dav, host: "A", conditional: false), b = try engine(dav, host: "B", conditional: false)
        _ = try await a.sync(local: ["one": v("1")], base: nil)
        let bBase = try await b.sync(local: ["one": v("1")], base: nil, choice: .merge).base
        dav.beforeCheck = {
            var doc = dav.current!
            doc.items["other"] = .init(value: .string("A"), modifiedAt: Date(), writerID: "A"); doc.revision += 1
            dav.overwrite(doc)
        }
        let result = try await b.sync(local: ["one": v("B")], base: bBase)
        #expect(dav.current?.values == ["one": v("B"), "other": v("A")] && result.items["other"] == v("A"))
    }

    @Test func aDeletionTravelsToTheOtherMac() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        let start: [String: JSONValue] = ["keep": v("1"), "drop": v("1")]
        let aBase = try await a.sync(local: start, base: nil).base
        let bBase = try await b.sync(local: start, base: nil, choice: .merge).base
        _ = try await a.sync(local: ["keep": v("1")], base: aBase)
        let result = try await b.sync(local: start, base: bBase)
        #expect(result.kind == .pulled && result.items == ["keep": v("1")])
    }

    @Test func aLostServerCopyIsRecreatedNotTreatedAsEveryoneDeletingEverything() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A")
        let base = try await a.sync(local: ["x": v("1")], base: nil).base
        dav.files = [:]; dav.etags = [:]
        let result = try await a.sync(local: ["x": v("1")], base: base)
        #expect(result.kind == .created && result.items == ["x": v("1")] && dav.current?.values == ["x": v("1")])
    }

    @Test func aCopyFromANewerPerchOrGarbageIsRefused() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A")
        _ = try await a.sync(local: ["x": v("1")], base: nil)
        var doc = dav.current!; doc.schemaVersion = 99; dav.overwrite(doc)
        await #expect(throws: WebDAVError.newerFormat(99)) { try await a.sync(local: ["x": v("1")], base: nil) }
        dav.files["state.json"] = Data("not json".utf8)
        await #expect(throws: WebDAVError.self) { try await a.sync(local: ["x": v("1")], base: nil) }
    }

    @Test func entriesRememberWhoChangedThemAndWhen() async throws {
        let dav = FakeDAV(), a = try engine(dav, host: "A"), b = try engine(dav, host: "B")
        let aBase = try await a.sync(local: ["one": v("1"), "two": v("1")], base: nil).base
        _ = aBase
        let bBase = try await b.sync(local: ["one": v("1"), "two": v("1")], base: nil, choice: .merge).base
        _ = try await b.sync(local: ["one": v("1"), "two": v("2")], base: bBase)
        #expect(dav.current?.items["two"]?.writerID == "B" && dav.current?.items["one"]?.writerID == "A")
    }
}

import Testing
@testable import RemapperCore

@Suite("Sync guard")
struct SyncGuardTests {
    @Test func aNormalLaunchMaySync() {
        #expect(SyncGuard.isAllowed(environment: ["HOME": "/Users/x"], arguments: ["/Applications/Perch.app/Contents/MacOS/TrackballRemapper"]))
        #expect(SyncGuard.isAllowed(environment: [:], arguments: ["Perch", "--settings"]))
    }
    @Test func scratchAndDemoRunsNeverSync() {
        #expect(!SyncGuard.isAllowed(environment: ["PERCH_AUTOMATION_DIR": "/tmp/x"], arguments: ["Perch"]))
        #expect(!SyncGuard.isAllowed(environment: ["PERCH_DEMO_HOME": "1"], arguments: ["Perch"]))
        #expect(!SyncGuard.isAllowed(environment: [:], arguments: ["Perch", "--config-file", "/tmp/c.json"]))
        #expect(!SyncGuard.isAllowed(environment: [:], arguments: ["Perch", "--presenting-demo", "/tmp/p"]))
    }
    @Test func aScratchRunWithItsOwnRegistryMaySync() {
        #expect(SyncGuard.isAllowed(environment: ["PERCH_REGISTRY_DIR": "/tmp/r", "PERCH_SYNC_URL": "http://localhost"], arguments: ["Perch"]))
    }
}
