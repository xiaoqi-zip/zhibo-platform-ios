import SwiftUI
import UIKit

/// 推流目标管理：增删改、一键切换、连通测试、粘贴拆分。
struct RTMPTargetsSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedRTMPTarget?
    @State private var showForm = false
    @State private var probeText: String?

    var body: some View {
        NavigationStack {
            List {
                if appState.targetStore.targets.isEmpty {
                    Text("还没有保存的推流目标，点右上角 + 添加。")
                        .foregroundStyle(.secondary)
                }
                ForEach(appState.targetStore.targets) { target in
                    targetRow(target)
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        appState.targetStore.delete(appState.targetStore.targets[index])
                    }
                }
            }
            .navigationTitle("推流目标管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = nil; showForm = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showForm) {
                RTMPTargetForm(target: editing)
                    .environmentObject(appState)
            }
            .alert("连通测试", isPresented: .constant(probeText != nil)) {
                Button("好") { probeText = nil }
            } message: {
                Text(probeText ?? "")
            }
        }
    }

    private func targetRow(_ target: SavedRTMPTarget) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name).font(.headline)
                Text(target.group).font(.caption).foregroundStyle(.secondary)
                Text(target.server).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if !target.note.isEmpty {
                    Text(target.note).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("设为当前目标") {
                    appState.applySavedTarget(target)
                    dismiss()
                }
                Button("编辑") { editing = target; showForm = true }
                Button("测试连通") { testConnectivity(target) }
                Button(role: .destructive) {
                    appState.targetStore.delete(target)
                } label: { Text("删除") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func testConnectivity(_ target: SavedRTMPTarget) {
        guard let endpoint = NetworkProbe.endpoint(from: target.server) else {
            probeText = "地址无法解析主机与端口。"
            return
        }
        Task {
            do {
                let result = try await NetworkProbe.tcpPing(host: endpoint.host, port: endpoint.port)
                await MainActor.run {
                    probeText = "连接成功：\(result.host):\(result.port)，延迟约 \(result.latencyMs) ms"
                }
            } catch {
                await MainActor.run {
                    probeText = "连接失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

/// 新增/编辑单个推流目标的表单。
struct RTMPTargetForm: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let target: SavedRTMPTarget?

    @State private var name = ""
    @State private var server = ""
    @State private var streamKey = ""
    @State private var note = ""
    @State private var group = "自定义"
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称（如：抖音直播）", text: $name)
                TextField("分组（如：抖音 / 快手 / 自定义）", text: $group)
                TextField("RTMP 地址，如 rtmp://host/live", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField(target == nil ? "Stream Key" : "Stream Key（留空表示不修改）", text: $streamKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if target == nil {
                    Button("粘贴完整地址自动拆分") { pasteAndSplit() }
                }
                TextField("备注", text: $note)
                if let error = validationError {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
            }
            .navigationTitle(target == nil ? "添加目标" : "编辑目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            }
            .onAppear {
                if let t = target {
                    name = t.name
                    server = t.server
                    note = t.note
                    group = t.group
                }
            }
        }
    }

    private func pasteAndSplit() {
        guard let text = UIPasteboard.general.string,
              let parsed = try? RTMPTargetParser.split(text) else {
            validationError = "剪贴板没有可识别的完整 RTMP 地址（需包含末尾 stream key）。"
            return
        }
        server = parsed.server
        streamKey = parsed.streamKey
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = "新目标"
        }
        validationError = nil
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationError = "请填写名称。"
            return
        }
        do {
            let validated = try RTMPTargetParser.validate(server: server, streamKey: streamKey)
            if let t = target {
                appState.targetStore.update(
                    t, name: trimmedName, server: validated.server,
                    streamKey: streamKey, note: note, group: group
                )
            } else {
                _ = appState.targetStore.add(
                    name: trimmedName, server: validated.server,
                    streamKey: validated.streamKey, note: note, group: group
                )
            }
            dismiss()
        } catch {
            validationError = error.localizedDescription
        }
    }
}
