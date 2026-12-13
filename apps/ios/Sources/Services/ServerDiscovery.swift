import Darwin
import Foundation

/// 在当前 Wi-Fi 的 /24 网段寻找栖息智播授权服务，无需 Bonjour 额外权限。
enum ServerDiscovery {
    private struct Health: Decodable {
        let status: String
        let service: String
    }

    static func discover(preferredAddress: String = "") async -> String? {
        let candidates = candidateAddresses(preferredAddress: preferredAddress)
        guard !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: String?.self, returning: String?.self) { group in
            let workerCount = min(16, candidates.count)
            for worker in 0..<workerCount {
                group.addTask {
                    var index = worker
                    while index < candidates.count {
                        if Task.isCancelled { return nil }
                        let address = candidates[index]
                        if await probe(address: address) { return address }
                        index += workerCount
                    }
                    return nil
                }
            }
            while let result = await group.next() {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }

    private static func probe(address: String) async -> Bool {
        guard let url = URL(string: address + "/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.7
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let health = try JSONDecoder().decode(Health.self, from: data)
            return health.status == "ok" && health.service == "qixi-zhibo"
        } catch {
            return false
        }
    }

    private static func candidateAddresses(preferredAddress: String) -> [String] {
        var prefixes = localIPv4Prefixes()
        if let host = URLComponents(string: preferredAddress)?.host, NetworkPolicy.isLocalHost(host) {
            let parts = host.split(separator: ".")
            if parts.count == 4 { prefixes.insert(parts.prefix(3).joined(separator: ".")) }
        }
        let localAddress = URLComponents(string: preferredAddress)?.host
        return prefixes.sorted().flatMap { prefix in
            (1...254).compactMap { host in
                let address = "\(prefix).\(host)"
                return address == localAddress ? nil : "http://\(address):8787"
            }
        }
    }

    private static func localIPv4Prefixes() -> Set<String> {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return [] }
        defer { freeifaddrs(interfaces) }
        var prefixes = Set<String>()
        var current = interfaces
        while let interface = current {
            defer { current = interface.pointee.ifa_next }
            let name = String(cString: interface.pointee.ifa_name)
            let flags = Int32(interface.pointee.ifa_flags)
            guard name == "en0", flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
                  let socketAddress = interface.pointee.ifa_addr,
                  socketAddress.pointee.sa_family == UInt8(AF_INET) else { continue }
            var ipv4 = socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &ipv4.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let parts = String(cString: buffer).split(separator: ".")
            if parts.count == 4 { prefixes.insert(parts.prefix(3).joined(separator: ".")) }
        }
        return prefixes
    }
}
