import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// 增强素材库：搜索、分类、排序、缩略图、重命名、预览、分享、重复检测。
struct MediaLibraryView: View {
    @EnvironmentObject private var playlist: PlaylistStore
    @EnvironmentObject private var unattended: UnattendedViewModel

    @State private var searchText = ""
    @State private var categoryFilter: MediaCategory?
    @State private var sortKey: SortKey = .createdAt
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var operationError: String?
    @State private var quickLookURL: URL?
    @State private var renamingItem: PlaylistItem?
    @State private var renameText = ""
    @StateObject private var cache = ThumbnailCache()

    private enum SortKey: String, CaseIterable, Identifiable {
        case createdAt, name, duration, size
        var id: String { rawValue }
        var title: String {
            switch self {
            case .createdAt: return "添加时间"
            case .name: return "名称"
            case .duration: return "时长"
            case .size: return "大小"
            }
        }
    }

    private var visibleItems: [PlaylistItem] {
        var list = playlist.items
        if let categoryFilter {
            list = list.filter { $0.resolvedCategory == categoryFilter }
        }
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kw.isEmpty {
            list = list.filter { $0.displayName.localizedCaseInsensitiveContains(kw) || $0.fileName.localizedCaseInsensitiveContains(kw) }
        }
        switch sortKey {
        case .name: list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .duration: list.sort { ($0.durationSeconds ?? 0) > ($1.durationSeconds ?? 0) }
        case .size: list.sort { ($0.fileSize ?? 0) > ($1.fileSize ?? 0) }
        case .createdAt: list.sort { $0.createdAt > $1.createdAt }
        }
        return list
    }

    var body: some View {
        List {
            statsSection
            filterSection
            importSection
            duplicatesSection
            itemsSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("素材库")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索素材名称")
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie, .video, .image, .audio], allowsMultipleSelection: true) { result in
            handleFileImport(result)
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
        .quickLookPreview($quickLookURL)
        .alert("重命名素材", isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) { renamingItem = nil }
            Button("保存") { commitRename() }
        } message: {
            Text("仅修改显示名称，不重命名文件。")
        }
    }

    private var statsSection: some View {
        Section {
            HStack(spacing: 16) {
                stat(title: "素材数", value: "\(playlist.items.count)")
                Divider()
                stat(title: "总时长", value: MediaMetadata.readableDuration(playlist.totalDurationSeconds))
                Divider()
                stat(title: "分类", value: "\(Set(playlist.items.map(\.resolvedCategory)).count) 类")
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(AppTheme.card)
    }

    private func stat(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold())
            Text(title).font(.caption2).foregroundStyle(AppTheme.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private var filterSection: some View {
        Section {
            Picker("分类", selection: $categoryFilter) {
                Text("全部").tag(MediaCategory?.none)
                ForEach(MediaCategory.allCases) { Text($0.title).tag(MediaCategory?.some($0)) }
            }
            Picker("排序", selection: $sortKey) {
                ForEach(SortKey.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("筛选与排序")
        } footer: {
            Text("这里的排序只影响本页显示，不改变无人直播的播放顺序；删除素材会同时把它从无人直播播放列表移除。")
        }
        .listRowBackground(AppTheme.card)
    }

    private var importSection: some View {
        Section {
            HStack {
                PhotosPicker(selection: $pickedPhotos, matching: .any(of: [.videos, .images])) {
                    Label("相册多选导入", systemImage: "photo.on.rectangle.angled")
                }
                .disabled(isImporting)
                Spacer()
                Button {
                    showFileImporter = true
                } label: {
                    Label("文件多选导入", systemImage: "folder.badge.plus")
                }
                .disabled(isImporting)
            }
            Label("导入时按文件内容哈希检测重复，重复文件会被拒绝", systemImage: "checkmark.shield")
                .font(.caption).foregroundStyle(AppTheme.muted)
            if isImporting {
                HStack { ProgressView(); Text("正在导入并计算指纹…").font(.footnote) }
            }
            if let operationError {
                ErrorBanner(message: operationError)
            }
        } header: {
            Text("导入素材")
        } footer: {
            Text("重复文件会被拒绝导入；旧素材的时长与大小会在后台自动补齐。")
        }
        .listRowBackground(AppTheme.card)
    }

    private var duplicatesSection: some View {
        Group {
            if !playlist.duplicateGroups.isEmpty {
                Section {
                    Label("检测到 \(playlist.duplicateGroups.reduce(0) { $0 + $1.count - 1 }) 个重复素材", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.orange)
                    ForEach(playlist.duplicateGroups, id: \.first?.id) { group in
                        Text(group.map(\.displayName).joined(separator: "、")).font(.caption).foregroundStyle(AppTheme.muted)
                    }
                    Button(role: .destructive) {
                        deduplicate()
                    } label: {
                        Label("一键去重（每组保留第一个）", systemImage: "trash")
                    }
                } header: {
                    Text("重复素材")
                }
                .listRowBackground(AppTheme.card)
            }
        }
    }

    private var itemsSection: some View {
        Section {
            if visibleItems.isEmpty {
                EmptyStateView(systemImage: "tray", title: "没有匹配的素材", message: "调整筛选条件或导入新素材。")
                    .listRowInsets(EdgeInsets())
            }
            ForEach(visibleItems) { item in
                NavigationLink {
                    MediaDetailView(item: item)
                } label: {
                    row(for: item)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deleteItem(item)
                    } label: { Label("删除", systemImage: "trash") }
                }
            }
        } header: {
            Text("素材列表（\(visibleItems.count)）")
        }
        .listRowBackground(AppTheme.card)
    }

    private func row(for item: PlaylistItem) -> some View {
        HStack(spacing: 12) {
            MediaThumbnail(item: item, cache: cache)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName).font(.headline).lineLimit(1)
                HStack(spacing: 8) {
                    Label(item.resolvedCategory.title, systemImage: item.resolvedCategory.systemImage)
                    Label(item.readableDuration, systemImage: "clock")
                    Label(item.readableSize, systemImage: "internaldrive")
                }
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button {
                renameText = item.displayName
                renamingItem = item
            } label: { Label("重命名", systemImage: "pencil") }
            Button { quickLookURL = item.localURL } label: { Label("预览", systemImage: "eye") }
            ShareLink(item: item.localURL, preview: SharePreview(item.displayName, image: Image(systemName: item.resolvedCategory.systemImage))) {
                Label("导出分享", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) { deleteItem(item) } label: { Label("删除", systemImage: "trash") }
        }
    }

    // MARK: - Actions

    private func commitRename() {
        guard let item = renamingItem else { return }
        playlist.rename(item, to: renameText)
        renamingItem = nil
    }

    private func deleteItem(_ item: PlaylistItem) {
        guard !unattended.isActive else {
            operationError = "无人直播正在播放，暂时不能删除素材。请先停止推流。"
            return
        }
        guard let index = playlist.items.firstIndex(where: { $0.id == item.id }) else { return }
        do { try playlist.delete(atOffsets: IndexSet(integer: index)) }
        catch { operationError = error.localizedDescription }
    }

    private func deduplicate() {
        guard !unattended.isActive else {
            operationError = "无人直播正在播放，暂时不能清理重复素材。请先停止推流。"
            return
        }
        var toDelete: [PlaylistItem] = []
        for group in playlist.duplicateGroups {
            // 保留最早添加的那一条，避免每次去重保留的条目不确定。
            guard let keep = group.min(by: { $0.createdAt < $1.createdAt }) else { continue }
            toDelete.append(contentsOf: group.filter { $0.id != keep.id })
        }
        for item in toDelete {
            if let index = playlist.items.firstIndex(where: { $0.id == item.id }) {
                try? playlist.delete(atOffsets: IndexSet(integer: index))
            }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        operationError = nil
        defer { isImporting = false; pickedPhotos = [] }
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "mov"
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
                try data.write(to: tempURL, options: .atomic)
                defer { try? FileManager.default.removeItem(at: tempURL) }
                try await playlist.importMedia(from: tempURL, suggestedName: "相册素材", detectDuplicates: true)
            } catch let e as MediaLibraryError {
                operationError = e.localizedDescription
            } catch {
                operationError = "相册素材导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        operationError = nil
        Task {
            isImporting = true
            defer { isImporting = false }
            do {
                let urls = try result.get()
                for url in urls {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    try await playlist.importMedia(from: url, suggestedName: url.deletingPathExtension().lastPathComponent, detectDuplicates: true)
                }
            } catch let e as MediaLibraryError {
                operationError = e.localizedDescription
            } catch {
                operationError = "文件导入失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Thumbnail

private final class ThumbnailCache: ObservableObject {
    // 用 NSCache 限制数量，长列表滚动不会把内存一直撑大；NSCache 自身线程安全。
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    func image(for item: PlaylistItem) -> UIImage? {
        cache.object(forKey: item.id.uuidString as NSString)
    }

    func load(for item: PlaylistItem) async -> UIImage? {
        if let img = image(for: item) { return img }
        let img = await Task.detached(priority: .utility) {
            MediaMetadata.thumbnail(for: item.localURL)
        }.value
        if let img { cache.setObject(img, forKey: item.id.uuidString as NSString) }
        return img
    }
}

private struct MediaThumbnail: View {
    let item: PlaylistItem
    let cache: ThumbnailCache
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: item.resolvedCategory.systemImage)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .task(id: item.id) {
            image = cache.image(for: item)
            if image == nil { image = await cache.load(for: item) }
        }
    }
}

// MARK: - Detail

private struct MediaDetailView: View {
    @EnvironmentObject private var playlist: PlaylistStore
    @EnvironmentObject private var unattended: UnattendedViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var quickLookURL: URL?
    let item: PlaylistItem

    /// 始终取素材库里的最新版本，避免重命名后仍显示旧名称。
    private var current: PlaylistItem {
        playlist.items.first(where: { $0.id == item.id }) ?? item
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(current.displayName).font(.title3.bold())
                    Label(current.fileName, systemImage: "doc").font(.caption).foregroundStyle(AppTheme.muted)
                }
            }
            Section("元数据") {
                row("分类", current.resolvedCategory.title)
                row("大小", current.readableSize)
                row("时长", current.readableDuration)
                if let hash = current.contentHash {
                    row("内容指纹", String(hash.prefix(16)) + "…")
                }
            }
            Section {
                Button {
                    quickLookURL = item.localURL
                } label: {
                    Label("预览", systemImage: "eye")
                }
                ShareLink(item: item.localURL, preview: SharePreview(current.displayName, image: Image(systemName: current.resolvedCategory.systemImage))) {
                    Label("导出分享", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    guard let index = playlist.items.firstIndex(where: { $0.id == item.id }) else { return }
                    do {
                        try playlist.delete(atOffsets: IndexSet(integer: index))
                        dismiss()
                    } catch {
                        // 删除失败时留在当前页，避免出现"已删除"的假象。
                    }
                } label: {
                    Label("从素材库删除", systemImage: "trash")
                }
                .disabled(unattended.isActive)
            }
        }
        .navigationTitle("素材详情")
        .navigationBarTitleDisplayMode(.inline)
        .listStyle(.insetGrouped)
        .quickLookPreview($quickLookURL)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(AppTheme.muted)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}
