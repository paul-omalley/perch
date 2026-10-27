import Foundation

/// The small pure part of the HTTP/1.1 server: reading a request head and writing a response head. The sockets are the host's.
public enum HTTPWire {
    public struct Head: Equatable {
        public var method: String
        public var target: String
        public var headers: [String: String]
        /// Bytes the head took, including the blank line.
        public var length: Int
        public var contentLength: Int
        public var chunked: Bool
        public var expectsContinue: Bool
    }

    public enum Parsed: Equatable { case head(Head), incomplete, invalid(String) }

    public static let maxHead = 16 * 1024

    /// Look for a complete request head at the start of `data`.
    public static func parseHead(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > maxHead ? .invalid("The request head is too large.") : .incomplete }
        guard end.lowerBound <= maxHead, let text = String(data: data[..<end.lowerBound], encoding: .utf8) else { return .invalid("The request head is not valid UTF-8.") }
        var lines = text.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ").map(String.init)
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/") else { return .invalid("Bad request line.") }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid("Bad header line.") }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var length = 0
        if let c = headers["content-length"] {
            guard let n = Int(c), n >= 0 else { return .invalid("Bad Content-Length.") }
            length = n
        }
        let chunked = (headers["transfer-encoding"] ?? "").lowercased().contains("chunked")
        return .head(Head(method: first[0].uppercased(), target: first[1], headers: headers, length: end.upperBound, contentLength: length, chunked: chunked,
                          expectsContinue: (headers["expect"] ?? "").lowercased() == "100-continue"))
    }

    public static func reason(_ status: Int) -> String {
        switch status {
        case 100: return "Continue"; case 200: return "OK"; case 202: return "Accepted"; case 400: return "Bad Request"; case 401: return "Unauthorized"
        case 403: return "Forbidden"; case 404: return "Not Found"; case 405: return "Method Not Allowed"; case 409: return "Conflict"
        case 412: return "Precondition Failed"; case 413: return "Payload Too Large"; case 415: return "Unsupported Media Type"; case 422: return "Unprocessable Entity"
        case 428: return "Precondition Required"; case 500: return "Internal Server Error"; case 501: return "Not Implemented"; case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"; default: return "Status"
        }
    }

    /// A response head. A fixed body gets `Content-Length`; a stream (`length` nil) is closed by the server.
    public static func responseHead(status: Int, headers: [String: String], length: Int?) -> Data {
        var out = "HTTP/1.1 \(status) \(reason(status))\r\n"
        var all = headers
        if let length { all["Content-Length"] = String(length) }
        for k in all.keys.sorted() { out += "\(k): \(all[k]!)\r\n" }
        out += "\r\n"
        return Data(out.utf8)
    }
}
