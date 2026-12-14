import SwiftUI
import UniformTypeIdentifiers

/// 设置模板与场景预设管理：保存当前设置、一键应用、重命名、删除、导入导出 JSON。
struct SettingsTemplatesView: View {
    @EnvironmentObject private var store: SettingsTemplateStore
    @Environment(\.dismiss) private var dismiss

    @State private var filter: SettingsTemplate.Kind?
    @State private var showSave = false
    @State private var saveName = ""
    @State private var saveKind: SettingsTemplate.Kind = .template
    @State private var renaming: SettingsTemplate?
    @State private var renameText = ""
    @State private var importError: String?
    @State private var appliedMessage: String?

    private var filtered: [SettingsTemplate] {
        guard let filter else { return store.templates }
        return store.templates.filter { $0.kind == filter }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Button {
                        saveKind = .template
                        saveName = "模板 \(dateTag())"
                        showSave = true
                    } label: {
                        Label("保存当前为模板", systemImage: "square.and.arrow.down")
                    }
                    Spacer()
                    Button {
                        saveKind = .scene
                        saveName = "场景 \(dateTag())"
                        showSave = true
                    } label: {
                        Label("保存为场景", systemImage: "rectangle.on.rectangle")
                    }
                }
                .buttonStyle(.bordered)

                Picker("筛选", selection: Binding(
                    get: { filter },
                    set: { filter = $0 }
                )) {
                    Text("全部").tag(nil as SettingsTemplate.Kind?)
                    ForEach(SettingsTemplate.Kind.allCases) { kind in
                        Text(kind.title).tag(SettingsTemplate.Kind?.some(kind))
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("保存与筛选")
            } footer: {
                Text("模板与场景都包含当前全部界面设置；密钥保存在 Keychain，不会写入导出文件。")
            }

            if filtered.isEmpty {
                Section {
                    EmptyStateView(
                        systemImage: "tray",
                        title: "暂无预设",
                        message: "点击上方按钮把当前设置保存为模板或场景。"
                    )
                }
            } else {
                Section("已保存（\(filtered.count)）") {
                    ForEach(filtered) { template in
                        templateRow(template)
                    }
                }
            }

            if let error = importError {
                Section { Text(error).foregroundStyle(.red) }
            }
            if let message = appliedMessage {
                Section { Text(message).foregroundStyle(AppTheme.success) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("设置模板 / 场景")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showImporter = true
                } label: {
                    Label("导入", systemImage: "square.and.arrow.up")
                }
            }
        }
        .alert("保存为\(saveKind.title)", isPresented: $showSave) {
            TextField("名称", text: $saveName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                _ = store.snapshot(name: name, kind: saveKind)
                AppLogger.shared.info("已保存\(saveKind.title)：\(name)")
            }
        }
        .alert("重命名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("确定") {
                if let t = renaming, !renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.rename(t, to: renameText)
                }
                renaming = nil
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
    }

    @State private var showImporter = false

    private func templateRow(_ template: SettingsTemplate) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(template.name).font(.subheadline.weight(.medium))
                HStack(spacing: 6) {
                    StatusBadge(text: template.kind.title, color: template.kind == .scene ? AppTheme.blue : AppTheme.orange)
                    Text(template.createdAt, style: .date)
                        .font(.caption2).foregroundStyle(AppTheme.muted)
                }
            }
            Spacer()
            Menu {
                Button("应用") { apply(template) }
                Button("重命名") {
                    renameText = template.name
                    renaming = template
                }
                if let url = store.exportFileURL(for: template) {
                    ShareLink(item: url) { Label("导出分享", systemImage: "square.and.arrow.up") }
                }
                Button(role: .destructive) {
                    store.delete(template)
                } label: { Label("删除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .listRowBackground(AppTheme.card)
    }

    private func apply(_ template: SettingsTemplate) {
        store.apply(template)
        appliedMessage = "已应用「\(template.name)」，界面已刷新。"
        AppLogger.shared.info("应用\(template.kind.title)：\(template.name)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { appliedMessage = nil }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            guard url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            let data = try Data(contentsOf: url)
            if let template = store.importData(data) {
                importError = nil
                appliedMessage = "已导入「\(template.name)」。"
            } else {
                importError = "文件不是有效的知栖智播设置模板。"
            }
        } catch {
            importError = "导入失败：\(error.localizedDescription)"
        }
    }

    private func dateTag() -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: Date())
    }
}
