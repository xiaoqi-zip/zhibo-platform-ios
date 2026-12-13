import Foundation
import Network

/// 开播前检查清单：权限、RTMP 配置、网络、连通性、编码参数。
struct PreflightItem: Identifiable, Equatable {
    enum Severity: String {
        case pass, warn, fail
        var color: String { rawValue }
    }

    let id = UUID()
    let title: String
    let detail: String
    let severity: Severity

    var ok: Bool { severity != .fail }
}

@MainActor
enum PreflightChecker {
    static func run(
        rtmpServer: String,
        streamKey: String,
        bitrateKbps: Int,
        framesPerSecond: Int,
        cameraGranted: Bool,
        microphoneGranted: Bool
    ) async -> [PreflightItem] {
        var items: [PreflightItem] = []

        // 权限
        items.append(PreflightItem(
            title: "相机权限",
            detail: cameraGranted ? "已授权" : "未授权，开播将没有画面",
            severity: cameraGranted ? .pass : .fail
        ))
        items.append(PreflightItem(
            title: "麦克风权限",
            detail: microphoneGranted ? "已授权" : "未授权，开播将没有声音",
            severity: microphoneGranted ? .pass : .fail
        ))

        // RTMP 配置
        let serverOK = !rtmpServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        items.append(PreflightItem(
            title: "RTMP 地址",
            detail: serverOK ? rtmpServer : "未填写",
            severity: serverOK ? .pass : .fail
        ))
        let keyOK = !streamKey.isEmpty
        items.append(PreflightItem(
            title: "Stream Key",
            detail: keyOK ? "已填写（保存在 Keychain）" : "未填写",
            severity: keyOK ? .pass : .fail
        ))

        // 网络在线
        let online = await isNetworkOnline()
        items.append(PreflightItem(
            title: "网络连接",
            detail: online ? "已连接网络" : "无可用网络，推流会失败",
            severity: online ? .pass : .fail
        ))

        // 编码参数
        items.append(PreflightItem(
            title: "视频码率",
            detail: bitrateKbps >= 300 ? "\(bitrateKbps) kbps" : "码率偏低（<300 kbps）",
            severity: bitrateKbps >= 300 ? .pass : .warn
        ))
        items.append(PreflightItem(
            title: "帧率",
            detail: framesPerSecond >= 12 ? "\(framesPerSecond) fps" : "帧率偏低（<12 fps）",
            severity: framesPerSecond >= 12 ? .pass : .warn
        ))

        // RTMP 连通性（仅在地址有效时测）
        if let endpoint = NetworkProbe.endpoint(from: rtmpServer) {
            do {
                let result = try await NetworkProbe.tcpPing(host: endpoint.host, port: endpoint.port)
                items.append(PreflightItem(
                    title: "RTMP 连通性",
                    detail: "连接成功，延迟约 \(result.latencyMs) ms",
                    severity: .pass
                ))
            } catch {
                items.append(PreflightItem(
                    title: "RTMP 连通性",
                    detail: "连接失败：\(error.localizedDescription)",
                    severity: .fail
                ))
            }
        } else if !serverOK {
            items.append(PreflightItem(
                title: "RTMP 连通性",
                detail: "地址无效，未测试",
                severity: .warn
            ))
        } else {
            items.append(PreflightItem(
                title: "RTMP 连通性",
                detail: "无法解析地址，未测试",
                severity: .warn
            ))
        }

        return items
    }

    private static func isNetworkOnline() async -> Bool {
        let monitor = NWPathMonitor()
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            var resumed = false
            monitor.pathUpdateHandler = { path in
                guard !resumed else { return }
                resumed = true
                monitor.cancel()
                cont.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue.global(qos: .userInitiated))
            // 兜底：1.5 秒内没回调就判为离线，避免阻塞开播流程。
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !resumed else { return }
                resumed = true
                monitor.cancel()
                cont.resume(returning: false)
            }
        }
    }
}
