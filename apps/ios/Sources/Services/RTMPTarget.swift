import Foundation

struct RTMPTarget: Equatable {
    let server: String
    let streamKey: String
}

enum RTMPTargetError: LocalizedError, Equatable {
    case empty
    case invalidServer
    case unsupportedScheme
    case missingApplication
    case missingStreamKey
    case invalidStreamKey

    var errorDescription: String? {
        switch self {
        case .empty: return "请输入 RTMP 地址与推流密钥。"
        case .invalidServer: return "RTMP 地址无效，需包含协议、主机和应用路径。"
        case .unsupportedScheme: return "仅支持 rtmp、rtmps、rtmpt 或 rtmpts 协议。"
        case .missingApplication: return "RTMP 地址缺少应用路径，例如 rtmp://host/live。"
        case .missingStreamKey: return "推流密钥为空。"
        case .invalidStreamKey: return "推流密钥不能包含空白字符。"
        }
    }
}

enum RTMPTargetParser {
    private static let supportedSchemes: Set<String> = ["rtmp", "rtmps", "rtmpt", "rtmpts"]

    static func split(_ fullAddress: String) throws -> RTMPTarget {
        let raw = fullAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            throw RTMPTargetError.empty
        }
        guard let schemeSeparator = raw.range(of: "://") else {
            throw RTMPTargetError.invalidServer
        }
        let authorityStart = schemeSeparator.upperBound
        guard let firstSlash = raw[authorityStart...].firstIndex(of: "/") else {
            throw RTMPTargetError.missingApplication
        }
        guard let lastSlash = raw[firstSlash...].lastIndex(of: "/"), lastSlash > firstSlash else {
            throw RTMPTargetError.missingStreamKey
        }
        let server = String(raw[..<lastSlash])
        let key = String(raw[raw.index(after: lastSlash)...])
        return try validate(server: server, streamKey: key)
    }

    static func validate(server: String, streamKey: String) throws -> RTMPTarget {
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty, !trimmedKey.isEmpty else {
            throw trimmedKey.isEmpty ? RTMPTargetError.missingStreamKey : RTMPTargetError.empty
        }
        guard var components = URLComponents(string: trimmedServer),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.fragment == nil else {
            throw RTMPTargetError.invalidServer
        }
        guard supportedSchemes.contains(scheme) else {
            throw RTMPTargetError.unsupportedScheme
        }
        guard !components.path.isEmpty, components.path != "/" else {
            throw RTMPTargetError.missingApplication
        }
        guard trimmedKey.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw RTMPTargetError.invalidStreamKey
        }
        components.scheme = scheme
        guard let normalizedServer = components.url?.absoluteString else {
            throw RTMPTargetError.invalidServer
        }
        return RTMPTarget(server: normalizedServer, streamKey: trimmedKey)
    }
}
