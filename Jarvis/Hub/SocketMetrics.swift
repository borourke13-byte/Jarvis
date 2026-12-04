import Foundation

/// Collects URLSession's timing report for each connection attempt, to see
/// how far a connection that never answered got (name lookup, connecting,
/// secure handshake, upgrade). Keeps no addresses or names, only timings,
/// the address family and the protocol.
final class SocketMetrics: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [Int: URLSessionTaskMetrics] = [:]

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock()
        reports[task.taskIdentifier] = metrics
        if reports.count > 20, let oldest = reports.keys.min() { reports[oldest] = nil }
        lock.unlock()
    }

    /// A short line such as "Reached: secure handshake · lookup 0.04 s ·
    /// connect 0.21 s · IPv6", or nil when there's no report yet.
    func summary(for taskId: Int) -> String? {
        lock.lock()
        let metrics = reports[taskId]
        lock.unlock()
        guard let metrics else { return nil }
        guard let t = metrics.transactionMetrics.last else { return "Reached: nothing sent (no network activity)" }
        func span(_ a: Date?, _ b: Date?) -> String? {
            guard let a, let b else { return nil }
            return String(format: "%.2f s", b.timeIntervalSince(a))
        }
        let reached: String
        if t.domainLookupStartDate != nil && t.domainLookupEndDate == nil {
            reached = "name lookup"
        } else if t.connectStartDate != nil && t.connectEndDate == nil && t.secureConnectionStartDate == nil {
            reached = "connecting"
        } else if t.secureConnectionStartDate != nil && t.secureConnectionEndDate == nil {
            reached = "secure handshake"
        } else if t.connectStartDate == nil && !t.isReusedConnection {
            reached = "never finished connecting"
        } else if t.responseStartDate == nil {
            reached = "waiting for the upgrade reply"
        } else {
            reached = "upgraded, waiting for the hub"
        }
        var parts = ["Reached: \(reached)"]
        if let lookup = span(t.domainLookupStartDate, t.domainLookupEndDate) { parts.append("lookup \(lookup)") }
        if let connect = span(t.connectStartDate, t.secureConnectionStartDate ?? t.connectEndDate) { parts.append("connect \(connect)") }
        if let tls = span(t.secureConnectionStartDate, t.secureConnectionEndDate) { parts.append("TLS \(tls)") }
        if let address = t.remoteAddress {
            parts.append(address.contains(":") ? "IPv6" : "IPv4")
        }
        if let proto = t.networkProtocolName { parts.append(proto) }
        if t.isProxyConnection { parts.append("via proxy") }
        if t.isCellular { parts.append("cellular") }
        return parts.joined(separator: " · ")
    }
}
