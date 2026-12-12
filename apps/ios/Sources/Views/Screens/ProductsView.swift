import SwiftUI

struct ProductsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editor: EditorContext?
    @State private var deleting: Product?
    @State private var operationError: String?

    var body: some View {
        Group {
            if appState.products.isEmpty && !appState.isLoadingProducts {
                EmptyStateView(
                    systemImage: "bag",
                    title: appState.isBackendConfigured ? "暂无产品" : "后端未配置",
                    message: appState.isBackendConfigured ? "点击右上角新建产品。" : "请先在设置中填写后端地址与 Token。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    if let error = operationError ?? appState.backendError {
                        ErrorBanner(message: error).padding(16)
                    }
                }
            } else {
                List {
                    if let error = operationError ?? appState.backendError {
                        ErrorBanner(message: error).listRowBackground(AppTheme.card)
                    }
                    ForEach(appState.products) { product in
                        Button {
                            editor = EditorContext(product: product)
                        } label: {
                            ProductRow(product: product)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { deleting = product } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .listRowBackground(AppTheme.card)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(AppTheme.navy)
        .navigationTitle("产品管理")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { await appState.refreshProducts() }
                } label: { Image(systemName: "arrow.clockwise") }
                .disabled(!appState.isBackendConfigured)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editor = EditorContext(product: .new()) } label: {
                    Image(systemName: "plus")
                }
                .disabled(!appState.isBackendConfigured)
            }
        }
        .loadingOverlay(appState.isLoadingProducts)
        .task { await appState.refreshProducts() }
        .sheet(item: $editor) { context in
            ProductEditView(product: context.product)
        }
        .alert("确认删除产品", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        )) {
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除", role: .destructive) {
                guard let product = deleting else { return }
                deleting = nil
                Task {
                    do { try await appState.deleteProduct(product) }
                    catch { operationError = error.localizedDescription }
                }
            }
        } message: {
            Text("将删除“\(deleting?.name ?? "")”，此操作会直接请求后端。")
        }
    }
}

private struct EditorContext: Identifiable {
    let id = UUID()
    let product: Product
}

private struct ProductRow: View {
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(product.name).font(.headline).foregroundStyle(.primary)
                Spacer()
                StatusBadge(text: product.enabled ? "已启用" : "已停用", color: product.enabled ? AppTheme.success : AppTheme.muted)
            }
            Text("\(product.category) · ¥\(NSDecimalNumber(decimal: product.price).stringValue)")
                .font(.subheadline).foregroundStyle(AppTheme.orange)
            if !product.description.isEmpty {
                Text(product.description).font(.footnote).foregroundStyle(AppTheme.muted).lineLimit(2)
            }
            HStack {
                Text(product.serviceArea.isEmpty ? "服务区域未填写" : product.serviceArea)
                Spacer()
                if product.updatedAt > 0 {
                    Text(product.updatedAt.unixMillisecondsDate, style: .date)
                }
            }
            .font(.caption).foregroundStyle(AppTheme.muted)
        }
        .padding(.vertical, 5)
    }
}

private struct ProductEditView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var product: Product
    @State private var sellingPointsText: String
    @State private var disclaimersText: String
    @State private var priceText: String
    @State private var isSaving = false
    @State private var error: String?

    init(product: Product) {
        _product = State(initialValue: product)
        _sellingPointsText = State(initialValue: product.sellingPoints.joined(separator: "\n"))
        _disclaimersText = State(initialValue: product.disclaimers.joined(separator: "\n"))
        _priceText = State(initialValue: NSDecimalNumber(decimal: product.price).stringValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("产品名称", text: $product.name)
                    TextField("分类", text: $product.category)
                    TextField("描述", text: $product.description, axis: .vertical).lineLimit(3...6)
                    TextField("价格", text: $priceText).keyboardType(.decimalPad)
                    TextField("服务区域", text: $product.serviceArea)
                    Toggle("启用产品", isOn: $product.enabled)
                }
                Section("卖点（每行一条）") {
                    TextEditor(text: $sellingPointsText).frame(minHeight: 100)
                }
                Section("免责声明（每行一条）") {
                    TextEditor(text: $disclaimersText).frame(minHeight: 100)
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.navy)
            .navigationTitle(product.id.isEmpty ? "新建产品" : "编辑产品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(isSaving)
                }
            }
            .loadingOverlay(isSaving, text: "正在保存")
        }
    }

    private func save() {
        let name = product.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            error = "产品名称不能为空。"
            return
        }
        guard let price = Decimal(string: priceText.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")), price >= 0 else {
            error = "请输入有效的非负价格。"
            return
        }
        product.name = name
        product.price = price
        product.sellingPoints = lines(sellingPointsText)
        product.disclaimers = lines(disclaimersText)
        product.updatedAt = Date().unixMilliseconds
        if product.id.isEmpty { product.createdAt = product.updatedAt }
        isSaving = true
        error = nil
        Task {
            do {
                try await appState.saveProduct(product)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            isSaving = false
        }
    }

    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
