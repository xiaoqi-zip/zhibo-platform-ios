import Foundation
import Network

/// 网络探测：对目标主机端口做 TCP 握手，返回延迟，用于开播前连通性检测。
enum NetworkProbe {
    struct ProbeResult {
        let host: String
        let port: UInt16
        let latencyMs: Int
    }

    /// 从 RTMP server 地址解析 host 与 port（默认 1935）。
    static func endpoint(from server: String) -> (host: String, port: UInt16)? {
        guard let components = URLComponents(string: server),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        let port = UInt16(components.port ?? 1935)
        return (host, port)
    }

    /// 建立 TCP 连接并返回握手耗时（毫秒）。超时或失败抛出。
    static func tcpPing(host: String, port: UInt16, timeout: TimeInterval = 6) async throws -> ProbeResult {
        let endpointPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(integerLiteral: 1935)
        let connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: endpointPort,
            using: .tcp
        )
        return try await withCheckedThrowingContinuation { continuation in
            let start = Date()
            var finished = false
            let finish: (Result<ProbeResult, Error>) -> Void = { result in
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = Int((Date().timeIntervalSince(start)) * 1000)
                    finish(.success(ProbeResult(host: host, port: port, latencyMs: ms)))
                case .failed(let error):
                    finish(.failure(error))
                default:
                    break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(.failure(NSError(
                    domain: "NetworkProbe",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "连接超时（\(Int(timeout)) 秒无响应）"]
                )))
            }
        }
    }
}
