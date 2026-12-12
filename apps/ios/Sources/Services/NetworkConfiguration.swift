import Foundation

enum ConfigurationError: LocalizedError {
    case invalidAddress
    case insecureRemoteHTTP
    case nonLocalComputer
    case invalidComputerToken
    case invalidPort
    case missingAudio

    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "服务地址无效，请输入完整的 http(s):// 地址。"
        case .insecureRemoteHTTP: return "明文 HTTP 仅限 localhost、.local 或局域网地址，远程服务请使用 HTTPS。"
        case .nonLocalComputer: return "电脑连接仅允许 localhost、.local 或局域网地址。"
        case .invalidComputerToken: return "电脑版副中控令牌至少需要 16 个字符。"
        case .invalidPort: return "端口必须在 1...65535 之间。"
        case .missingAudio: return "后端响应中没有可用的 TTS 音频。"
        }
    }
}

enum NetworkPolicy {
    static func isLocalHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let zone = host.firstIndex(of: "%") {
            host = String(host[..<zone])
        }
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" {
            return true
        }
        let ipv4 = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = ipv4.compactMap { Int($0) }
        if ipv4.count == 4, octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) {
            if octets[0] == 10 || octets[0] == 127 { return true }
            if octets[0] == 192 && octets[1] == 168 { return true }
            if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
            if octets[0] == 169 && octets[1] == 254 { return true }
            return false
        }
        if host.contains(":") {
            if host.hasPrefix("fc") || host.hasPrefix("fd") { return true }
            if let first = host.split(separator: ":").first,
               let value = UInt16(first, radix: 16), (0xfe80...0xfebf).contains(value) {
                return true
            }
        }
        return false
    }
}

struct BackendConfiguration: Sendable {
    let baseURL: URL
    let token: String

    init(baseURLString: String, token: String) throws {
        let text = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw ConfigurationError.invalidAddress
        }
        if scheme == "http" && !NetworkPolicy.isLocalHost(host) {
            throw ConfigurationError.insecureRemoteHTTP
        }
        components.scheme = scheme
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if components.path.isEmpty {
            components.path = ""
        } else {
            components.path = "/" + components.path
        }
        guard let url = components.url else {
            throw ConfigurationError.invalidAddress
        }
        baseURL = url
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func url(path: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let reference = URLComponents(string: path)
        let referencePath = reference?.path ?? path
        let prefix = components.path == "/" ? "" : components.path
        components.path = prefix + (referencePath.hasPrefix("/") ? referencePath : "/" + referencePath)
        components.query = reference?.query
        components.fragment = nil
        return components.url!
    }

    func webSocketURL(path: String = "/ws") -> URL {
        var components = URLComponents(url: url(path: path), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        return components.url!
    }
}

struct ComputerConfiguration: Sendable {
    let host: String
    let port: Int
    let token: String

    init(host: String, port: Int, token: String) throws {
        let cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, NetworkPolicy.isLocalHost(cleaned) else {
            throw ConfigurationError.nonLocalComputer
        }
        guard (1...65_535).contains(port) else {
            throw ConfigurationError.invalidPort
        }
        let cleanedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanedToken.count >= 16 else {
            throw ConfigurationError.invalidComputerToken
        }
        self.host = cleaned
        self.port = port
        self.token = cleanedToken
    }

    func url(path: String) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = path
        return components.url!
    }

    func webSocketURL() -> URL {
        var components = URLComponents(url: url(path: "/ws"), resolvingAgainstBaseURL: false)!
        components.scheme = "ws"
        return components.url!
    }
}
