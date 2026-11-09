import Foundation
@testable import RemapperCore
import Testing

// Unit tests for the pure parts of the extras and diagnostics areas, and the CLI's doctor --check and --fix. The routes are covered by the conformance cases.

@Suite("Extras and diagnostics")
struct ExtrasApiTests {
    @Test func daysAreReadTheWayThePageReadsThem() throws {
        func days(_ v: JSONValue) -> [String]? { if case .success(let d) = KeepAwakeApi.parseDays(v) { return d }; return nil }
        #expect(days("weekdays") == ["monday", "tuesday", "wednesday", "thursday", "friday"])
        #expect(days(["sun", "monday", "Mon"]) == ["monday", "sunday"])
        #expect(days("weekends, monday") == ["monday", "saturday", "sunday"])
        #expect(days("every-day")?.count == 7 && days("")?.count == 7)
        #expect(days("someday") == nil && days(3) == nil)
    }

    @Test func timesAreHHmm() {
        #expect(KeepAwakeApi.clockTime("9:05") == "09:05" && KeepAwakeApi.clockTime(" 17:30 ") == "17:30")
        #expect(KeepAwakeApi.clockTime("24:00") == nil && KeepAwakeApi.clockTime("9") == nil && KeepAwakeApi.clockTime("9:5") == nil)
    }

    @Test func secretsAreTakenOut() {
        func r(_ s: String, known: [String] = []) -> String { SecretFilter.redact(s, known: known).text }
        #expect(r("go to https://paul:hunter2@dav.example.com/x?token=abc") == "go to https://***@dav.example.com/x?token=***")
        #expect(r("Authorization: Bearer abcdef123456") == "Authorization: *** ***")
        #expect(r("passphrase: \"correct horse\" next") == "passphrase: *** next")
        #expect(r("key " + String(repeating: "ab", count: 20)) == "key ***")
        #expect(r("the token is SECRET-VALUE-1 ok", known: ["SECRET-VALUE-1"]) == "the token is *** ok")
        #expect(r("nothing to hide here: 12345") == "nothing to hide here: 12345")
        #expect(SecretFilter.redact("password=a token=b").redactions == 2)
        #expect(SecretFilter.hostOnly("https://u:p@dav.example.com:8443/perch?x=1") == "dav.example.com:8443" && SecretFilter.hostOnly("dav.example.com/perch") == "dav.example.com")
    }

    @Test func diskWordsAreWholeNumbers() {
        #expect(DiagnosticsMoreChecks.gigabytes(400_000_000) == "0.4" && DiagnosticsMoreChecks.gigabytes(120_000_000_000) == "120.0")
    }

    // MARK: perch doctor --check and --fix

    private func doctor(_ args: [String], discovery: CliDiscoveryResult) -> (code: Int32, out: String, err: String, env: ScriptedCliEnvironment) {
        let env = ScriptedCliEnvironment()
        env.discovery = discovery
        let runner = CliRunner(env: env)
        var out = "", err = ""
        runner.stdout = { out += $0 }; runner.stderr = { err += $0 }
        let code = runner.run(["doctor"] + args)
        return (code, out, err, env)
    }

    @Test func checkKeepsOnlyTheNamedChecks() {
        let r = doctor(["--check", "connect"], discovery: .missing(path: "/x/automation.json"))
        #expect(r.out.contains("connect.discovery") && !r.out.contains("version.tool"))
        #expect(r.code == 1)                                           // a failed check, and only client checks were asked for
        let unknown = doctor(["--check", "nope"], discovery: .missing(path: "/x/automation.json"))
        #expect(unknown.code == 2 && unknown.err.contains("There is no check called \"nope\"") && unknown.err.contains("connect.discovery"))
    }

    @Test func fixRemovesAStaleDiscoveryFileAndItsToken() {
        let stale = CliDiscovery(port: 1, token: "", pid: 4242, path: "/data/automation.json")
        let r = doctor(["--fix"], discovery: .stale(stale))
        #expect(r.env.removed == ["/data/automation.json", "/data/automation.token"])
        #expect(r.out.hasPrefix("Fixed: Removed /data/automation.json"))
        #expect(r.code == 3)
        let live = doctor(["--fix"], discovery: .found(CliDiscovery(port: 1, token: "t", pid: 4242, path: "/data/automation.json")))
        #expect(live.env.removed.isEmpty)
    }
}
