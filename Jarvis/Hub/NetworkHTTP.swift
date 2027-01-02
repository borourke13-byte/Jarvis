import Foundation
import Network

/// A small HTTPS client on Network.framework, for the hub's plain web
/// requests (camera pictures, calendar, car pictures) when Jarvis is on the
/// away address over the Network WebSocket, because URLSession's
/// connections there have stalled on cellular. One request per connection,
/// HTTP/1.1, "Connection: close".
enum NetworkHTTP {
    struct Response {
        let status: Int
        let body: Data
    }

    static func send(_ request: URLRequest, timeout: TimeInterval) async throws -> Response {
        guard let url = request.url, let host = url.host else { throw URLError(.badURL) }
        let secure = url.scheme?.lowercased() == "https"
        let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? (secure ? 443 : 80))) ?? (secure ? .https : .http)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: secure ? .tls : .tcp)

        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query, !query.isEmpty { path += "?" + query }
        var head = "\(request.httpMethod ?? "GET") \(path) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\nAccept-Encoding: identity\r\n"
        for (name, value) in request.allHTTPHeaderFields ?? [:] { head += "\(name): \(value)\r\n" }
        let body = request.httpBody ?? Data()
        if !body.isEmpty || request.httpMethod == "POST" { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        let message = Data(head.utf8) + body

        let box = ResultBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Response, Error>) in
                box.continuation = continuation
                let queue = DispatchQueue(label: "jarvis.http")
                queue.asyncAfter(deadline: .now() + timeout) {
                    box.finish(.failure(URLError(.timedOut)))
                    connection.cancel()
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: message, completion: .contentProcessed { error in
                            if let error { box.finish(.failure(error)); connection.cancel() }
                        })
                        receive(connection, into: Data(), box: box)
                    case .failed(let error):
                        box.finish(.failure(error))
                        connection.cancel()
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
            connection.cancel()
        }
    }

    /// Reads until the hub closes the connection, then parses the reply.
    private static func receive(_ connection: NWConnection, into buffer: Data, box: ResultBox) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let error, buffer.isEmpty {
                box.finish(.failure(error))
                connection.cancel()
                return
            }
            if isComplete || error != nil {
                box.finish(parse(buffer))
                connection.cancel()
                return
            }
            receive(connection, into: buffer, box: box)
        }
    }

    private static func parse(_ raw: Data) -> Result<Response, Error> {
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)) else { return .failure(URLError(.cannotParseResponse)) }
        let head = String(decoding: raw[..<split.lowerBound], as: UTF8.self)
        var body = Data(raw[split.upperBound...])
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2, let status = Int(parts[1]) else { return .failure(URLError(.cannotParseResponse)) }
        let chunked = lines.dropFirst().contains {
            $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked")
        }
        if chunked { body = dechunk(body) }
        return .success(Response(status: status, body: body))
    }

    private static func dechunk(_ data: Data) -> Data {
        var out = Data()
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex, let lineEnd = data.range(of: crlf, in: index..<data.endIndex) {
            let sizeText = String(decoding: data[index..<lineEnd.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let start = lineEnd.upperBound
            let end = min(start + size, data.endIndex)
            out.append(data[start..<end])
            index = min(end + 2, data.endIndex)
        }
        return out
    }

    /// Resumes the continuation exactly once.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        var continuation: CheckedContinuation<Response, Error>?
        func finish(_ result: Result<Response, Error>) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }
    }
}
