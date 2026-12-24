import Foundation
import Network

/// The live line to the hub. Two ways to open it: URLSession's WebSocket
/// (the usual one), and Network.framework's, used for the away address when
/// URLSession's doesn't get through (seen on cellular, where Safari could
/// reach the same address but URLSession's WebSocket sat silent).
protocol HubSocket: AnyObject, Sendable {
    /// "URLSession" or "Network", for Settings > Connection details.
    var transportName: String { get }
    /// URLSession's task number, to look up its timing report.
    var metricsId: Int? { get }
    func start()
    func sendText(_ text: String) async throws
    /// The next whole message from the hub.
    func receiveData() async throws -> Data
    func sendPing(_ done: @escaping @Sendable (Error?) -> Void)
    func close()
}

enum HubSocketError: LocalizedError {
    case closed
    var errorDescription: String? { "The hub closed the connection." }
}

final class URLSessionHubSocket: HubSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(session: URLSession, url: URL) {
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = 64 * 1024 * 1024 // get_states can be large
    }

    var transportName: String { "URLSession" }
    var metricsId: Int? { task.taskIdentifier }
    func start() { task.resume() }

    func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receiveData() async throws -> Data {
        switch try await task.receive() {
        case .string(let text): return Data(text.utf8)
        case .data(let bytes): return bytes
        @unknown default: throw HubError.unexpected("unknown message")
        }
    }

    func sendPing(_ done: @escaping @Sendable (Error?) -> Void) {
        task.sendPing { error in done(error) }
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }
}

final class NetworkHubSocket: HubSocket, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "jarvis.hubsocket")

    init(url: URL) {
        let parameters: NWParameters = url.scheme?.lowercased() == "wss" ? .tls : .tcp
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 64 * 1024 * 1024
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
    }

    var transportName: String { "Network" }
    var metricsId: Int? { nil }

    func start() {
        connection.stateUpdateHandler = { [connection] state in
            // A connection that fails or is refused ends any waiting receive.
            if case .failed = state { connection.cancel() }
        }
        connection.start(queue: queue)
    }

    func sendText(_ text: String) async throws {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(text.utf8), contentContext: context, isComplete: true,
                            completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    func receiveData() async throws -> Data {
        while true {
            let (data, opcode) = try await receiveOne()
            switch opcode {
            case .text, .binary: return data ?? Data()
            case .close: throw HubSocketError.closed
            default: continue // pings and pongs are handled by the framework
            }
        }
    }

    private func receiveOne() async throws -> (Data?, NWProtocolWebSocket.Opcode?) {
        try await withCheckedThrowingContinuation { continuation in
            connection.receiveMessage { content, context, _, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if content == nil && metadata == nil {
                    // Nothing and no error: the connection has ended.
                    continuation.resume(throwing: HubSocketError.closed)
                    return
                }
                continuation.resume(returning: (content, metadata?.opcode))
            }
        }
    }

    func sendPing(_ done: @escaping @Sendable (Error?) -> Void) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        metadata.setPongHandler(queue) { error in done(error) }
        let context = NWConnection.ContentContext(identifier: "ping", metadata: [metadata])
        connection.send(content: Data(), contentContext: context, isComplete: true, completion: .contentProcessed { error in
            if let error { done(error) }
        })
    }

    func close() { connection.cancel() }
}
