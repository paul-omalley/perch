import Foundation

/// The constants of API 2.0 (docs/cli-api-v2.md sections 1.4 and 2).
public enum AutomationAPI {
    public static let version = "2.0"
    public static let major = 2
    public static let apis = ["v1", "v2"]
    public static let bodyLimit = 5 * 1024 * 1024
    public static let v1BodyLimit = 64 * 1024
    public static let headerTimeout: TimeInterval = 10
    public static let bodyTimeout: TimeInterval = 15
    public static let handlerTimeout: TimeInterval = 30
    public static let mainThreadTimeout: TimeInterval = 10
    public static let maxConnections = 32
    public static let maxEventStreams = 8
    public static let jobsRetained = 100
    public static let eventsRetained = 500
    public static let eventQueue = 256
    public static let defaultHeartbeat = 15
    public static let maxWait = 120
    public static let maxJobWait = 60
}

/// The error codes of section 3.2, with the HTTP status and CLI exit code each one maps to.
public enum ApiErrorCode: String, CaseIterable, Sendable {
    case invalidArgument = "invalid-argument", validationFailed = "validation-failed", unauthorized, permissionDenied = "permission-denied"
    case tierDenied = "tier-denied", needsConfirmation = "needs-confirmation", notFound = "not-found", ambiguous, conflict, busy
    case unsupportedOnPlatform = "unsupported-on-platform", timeout, cancelled, notRunning = "not-running", `internal`

    public var httpStatus: Int {
        switch self {
        case .invalidArgument: return 400
        case .validationFailed: return 422
        case .unauthorized: return 401
        case .permissionDenied, .tierDenied: return 403
        case .needsConfirmation: return 428
        case .notFound: return 404
        case .ambiguous, .busy: return 409
        case .conflict: return 412
        case .unsupportedOnPlatform: return 501
        case .timeout: return 504
        case .cancelled: return 200
        case .notRunning: return 503
        case .internal: return 500
        }
    }

    public var exitCode: Int32 {
        switch self {
        case .internal: return 1
        case .invalidArgument: return 2
        case .notRunning: return 3
        case .unauthorized: return 4
        case .validationFailed: return 5
        case .permissionDenied, .tierDenied: return 6
        case .unsupportedOnPlatform: return 7
        case .notFound: return 8
        case .timeout: return 9
        case .conflict, .busy: return 10
        case .cancelled: return 11
        case .ambiguous: return 12
        case .needsConfirmation: return 13
        }
    }

    /// The code for an exit status, for the rare place that goes backwards (tests).
    public static func forExit(_ code: Int32) -> ApiErrorCode? { allCases.first { $0.exitCode == code && $0 != .tierDenied && $0 != .busy } }
}

/// A typed failure: becomes the `error` member of an envelope, or a job's `error`.
public struct Failure: Error, Equatable, Sendable {
    public var code: ApiErrorCode
    public var message: String
    public var details: JSONValue?
    public var hint: String?
    /// Overrides the code's usual HTTP status (405, 413, 415, 503 for a full server).
    public var status: Int?
    public var headers: [String: String]

    public init(_ code: ApiErrorCode, _ message: String, details: JSONValue? = nil, hint: String? = nil, status: Int? = nil, headers: [String: String] = [:]) {
        self.code = code; self.message = message; self.details = details; self.hint = hint; self.status = status; self.headers = headers
    }

    public var httpStatus: Int { status ?? code.httpStatus }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["code": .string(code.rawValue), "message": .string(message)]
        if let details { o["details"] = details }
        if let hint { o["hint"] = .string(hint) }
        return .object(o)
    }

    public static func from(json: JSONValue?) -> Failure? {
        guard let json, let c = json["code"]?.asString, let code = ApiErrorCode(rawValue: c) else { return nil }
        return Failure(code, json["message"]?.asString ?? "", details: json["details"], hint: json["hint"]?.asString)
    }

    // MARK: Common failures

    public static func invalid(_ message: String, reason: String, member: String? = nil, flag: String? = nil, suggestion: String? = nil, hint: String? = nil, status: Int? = nil) -> Failure {
        var d: [String: JSONValue] = ["reason": .string(reason)]
        if let member { d["member"] = .string(member) }
        if let flag { d["flag"] = .string(flag) }
        if let suggestion { d["suggestion"] = .string(suggestion) }
        return Failure(.invalidArgument, message, details: .object(d), hint: hint, status: status)
    }

    public static func notFound(kind: String, ref: String, message: String? = nil, hint: String? = nil) -> Failure {
        Failure(.notFound, message ?? "There is no \(kind) called \"\(ref)\".", details: ["kind": .string(kind), "ref": .string(ref)], hint: hint)
    }

    public static func validation(_ message: String, problems: [JSONValue], hint: String? = nil) -> Failure {
        Failure(.validationFailed, message, details: ["problems": .array(problems)], hint: hint)
    }

    public static func problem(path: String, code: String, message: String, allowed: [String]? = nil, min: Double? = nil, max: Double? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["path": .string(path), "code": .string(code), "message": .string(message)]
        if let allowed { o["allowed"] = .array(allowed.map { .string($0) }) }
        if let min { o["min"] = .number(min) }
        if let max { o["max"] = .number(max) }
        return .object(o)
    }

    public static func unsupported(feature: String, platform: String, reason: String) -> Failure {
        Failure(.unsupportedOnPlatform, reason, details: ["feature": .string(feature), "platform": .string(platform), "reason": .string(reason)])
    }

    public static func permission(_ permission: String, message: String, pane: String? = nil, hint: String? = nil) -> Failure {
        var d: [String: JSONValue] = ["permission": .string(permission)]
        if let pane { d["pane"] = .string(pane) }
        return Failure(.permissionDenied, message, details: .object(d), hint: hint)
    }

    public static func busy(_ message: String, jobId: String? = nil) -> Failure {
        Failure(.busy, message, details: jobId.map { ["jobId": .string($0)] })
    }

    public static func internalError(_ message: String = "Perch hit an unexpected problem.") -> Failure { Failure(.internal, message) }
}
