import SwiftUI

/// 话术库管理：增删改、设为开播欢迎语、本地系统 TTS 试听。
struct ScriptLibraryView: View {
    @ObservedObject private var library = ScriptLibrary.shared
    @StateObject private var speech = SpeechService.shared
    @State private var editing: ScriptItem?
    @State private var showEditor = false
    @State private var searchText = ""

    private var visibleScripts: [ScriptItem] {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return library.scripts }
        return library.scripts.filter {
            $0.title.localizedCaseInsensitiveContains(kw) ||
            $0.content.localizedCaseInsensitiveContains(kw) ||
            $0.keywords.contains { $0.localizedCaseInsensitiveContains(kw) }
        }
    }

    var body: some View {
        List {
            if let welcome = library.welcomeScript {
                Section {
                    HStack {
                        Label("开播欢迎语已启用", systemImage: "megaphone.fill")
                            .foregroundStyle(AppTheme.blue)
                        Spacer()
                        Button("试听") { speech.speak(welcome.content) }
                            .font(.caption)
                    }
                    Text(welcome.content).font(.footnote).foregroundStyle(AppTheme.muted)
                } header: {
                    Text("欢迎语")
                }
                .listRowBackground(AppTheme.card)
            }

            Section {
                if visibleScripts.isEmpty {
                    EmptyStateView(systemImage: "text.bubble", title: "暂无话术", message: "点击右上角新建一条话术。")
                        .listRowInsets(EdgeInsets())
                }
                ForEach(visibleScripts) { script in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(script.title).font(.headline)
                            if script.isWelcome {
                                Label("欢迎语", systemImage: "megaphone.fill")
                                    .font(.caption2)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(AppTheme.blue.opacity(0.18), in: Capsule())
                            }
                            Spacer()
                        }
                        Text(script.content).font(.footnote).foregroundStyle(AppTheme.muted).lineLimit(2)
                        if !script.keywords.isEmpty {
                            Text("关键词：" + script.keywords.joined(separator: "、"))
                                .font(.caption2).foregroundStyle(AppTheme.orange)
                        }
                    }
                    .contextMenu {
                        Button { speech.speak(script.content) } label: { Label("系统 TTS 朗读", systemImage: "speaker.wave.2") }
                        Button { library.setWelcome(script) } label: { Label("设为欢迎语", systemImage: "megaphone") }
                        Button { editing = script; showEditor = true } label: { Label("编辑", systemImage: "pencil") }
                        Button(role: .destructive) { library.delete(script) } label: { Label("删除", systemImage: "trash") }
                    }
                }
                .onDelete { offsets in
                    // 搜索过滤后列表索引与完整数组不一致，必须按条目本身删除。
                    let targets = offsets.compactMap { visibleScripts.indices.contains($0) ? visibleScripts[$0] : nil }
                    targets.forEach { library.delete($0) }
                }
            } header: {
                Text("话术列表（\(visibleScripts.count)）")
            }
            .listRowBackground(AppTheme.card)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("话术库")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题/内容/关键词")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = nil; showEditor = true } label: { Image(systemName: "plus") }
            }
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        .sheet(isPresented: $showEditor) {
            ScriptEditorView(existing: editing)
                .environmentObject(library)
        }
        // 这里不能停朗读：无人直播可能正在播欢迎语，离开话术库页不应打断它。
        // 试听由编辑器自己负责在关闭时停止。
    }
}

private struct ScriptEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let existing: ScriptItem?
    @State private var title = ""
    @State private var content = ""
    @State private var keywordsText = ""
    @State private var isWelcome = false
    @StateObject private var speech = SpeechService.shared

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("例如：引导关注", text: $title)
                }
                Section("内容") {
                    TextField("话术正文", text: $content, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section("触发关键词（可选，逗号分隔）") {
                    TextField("关注, 订阅", text: $keywordsText)
                }
                Section {
                    Toggle("设为开播欢迎语", isOn: $isWelcome)
                }
                Section {
                    HStack {
                        Text("朗读语速")
                        Slider(value: $speech.rate, in: 0.1...1.0) {
                            Text("语速")
                        } minimumValueLabel: {
                            Text("慢")
                        } maximumValueLabel: {
                            Text("快")
                        }
                        Text(String(format: "%.1f", speech.rate)).monospacedDigit()
                    }
                    Button {
                        speech.speak(content.isEmpty ? "这是一段试听文本。" : content)
                    } label: {
                        Label(speech.isSpeaking ? "正在朗读…" : "系统 TTS 试听", systemImage: "speaker.wave.2")
                    }
                } header: {
                    Text("试听")
                } footer: {
                    Text("仅通过本机扬声器朗读，不会进入推流音频。")
                }
            }
            .navigationTitle(existing == nil ? "新建话术" : "编辑话术")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save(); dismiss() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear {
            if let existing {
                title = existing.title
                content = existing.content
                keywordsText = existing.keywords.joined(separator: ", ")
                isWelcome = existing.isWelcome
            }
        }
        .onDisappear { speech.stop() }
    }

    private func save() {
        let keywords = keywordsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let existing {
            ScriptLibrary.shared.update(existing, title: title, content: content, keywords: keywords, isWelcome: isWelcome)
        } else {
            ScriptLibrary.shared.add(title: title, content: content, keywords: keywords, isWelcome: isWelcome)
        }
    }
}
