import SwiftUI

/// 启动门禁：未激活 / 被锁定时只能看到授权页，激活后才进入主界面。
struct RootGateView: View {
    @EnvironmentObject private var license: LicenseService
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch license.phase {
            case .checking:
                LicenseSplashView()
            case .active:
                RootTabView()
            case .activation, .locked:
                ActivationGateView()
            }
        }
        .task {
            await license.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await license.recheckOnForeground() }
            }
        }
    }
}

/// 启动校验中的过渡页
struct LicenseSplashView: View {
    var body: some View {
        ZStack {
            AppTheme.navy.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "antenna.radiowaves.left.and.right.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(AppTheme.orange)
                Text("正在校验授权…")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                ProgressView()
            }
        }
    }
}

/// 首次激活 / 被锁定时的全屏门禁页，横屏自动切换为左右布局。
struct ActivationGateView: View {
    private enum Method: String, CaseIterable {
        case key = "完整密钥"
        case pair = "6 位短码"
    }

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var license: LicenseService
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var method = Method.key
    @State private var key = ""
    @State private var pairCode = ""
    @State private var server = ""
    @State private var showScanner = false
    @State private var isDiscovering = false
    @FocusState private var keyFocused: Bool

    private var lockedReason: String? {
        if case .locked(let reason) = license.phase { return reason }
        return nil
    }

    private var canSubmit: Bool {
        guard !license.isBusy, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return method == .key
            ? !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            : pairCode.count == 6
    }

    var body: some View {
        ZStack {
            AppTheme.navy.ignoresSafeArea()
            radialGlow
            ScrollView {
                Group {
                    if verticalSizeClass == .compact {
                        HStack(alignment: .top, spacing: 28) {
                            header.frame(maxWidth: 260)
                            VStack(spacing: 16) {
                                gateContent
                                footer
                            }
                        }
                    } else {
                        VStack(spacing: 22) {
                            header
                            gateContent.frame(maxWidth: 520)
                            footer
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, verticalSizeClass == .compact ? 22 : 40)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            guard server.isEmpty else { return }
            let saved = license.savedServerAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            if !saved.isEmpty {
                server = saved
            } else if let host = URLComponents(string: appState.backendBaseURLString)?.host,
                      !ServerDiscovery.isLoopback(host) {
                server = appState.backendBaseURLString
            }
            if server.isEmpty {
                // 进入激活页先自动找一次，省去手输 IP
                discoverServer()
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            ActivationScannerSheet(onCode: handleScannedCode, onError: { message in
                license.errorMessage = message
            })
        }
    }

    @ViewBuilder
    private var gateContent: some View {
        if let reason = lockedReason {
            lockedCard(reason: reason)
        } else {
            activationCard
        }
    }

    private var radialGlow: some View {
        ZStack {
            Circle()
                .fill(AppTheme.orange.opacity(0.16))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(y: -220)
            Circle()
                .fill(AppTheme.blue.opacity(0.12))
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .offset(x: 140, y: 260)
        }
        .allowsHitTesting(false)
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(
                        colors: [AppTheme.orange, Color(red: 0.98, green: 0.30, blue: 0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 68, height: 68)
                    .shadow(color: AppTheme.orange.opacity(0.45), radius: 18, y: 8)
                Image(systemName: "video.badge.waveform.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text("栖息智播")
                .font(.title2.weight(.bold))
            Text(lockedReason == nil ? "扫码、短码或密钥，任选一种激活" : "授权已失效")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.bottom, 4)
    }

    private var activationCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            Picker("激活方式", selection: $method) {
                ForEach(Method.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            field(title: "授权服务器", hint: "同一 Wi-Fi 可自动寻找；不同网络填后台保存的 HTTPS 穿透地址") {
                TextField("http://电脑IP:8787 或 https://穿透域名", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.subheadline, design: .monospaced))
            }

            Button(action: discoverServer) {
                HStack(spacing: 8) {
                    if isDiscovering {
                        ProgressView()
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    Text(isDiscovering ? "正在当前 Wi-Fi 网段寻找…" : "自动找电脑")
                        .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 9)
            }
            .buttonStyle(.bordered)
            .disabled(isDiscovering || license.isBusy)

            if method == .key {
                field(title: "授权密钥", hint: "可粘贴完整密钥；管理员万能密码也在此输入") {
                    TextField("QXZB-XXXX-XXXX-XXXX-XXXX", text: $key)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .font(.system(.subheadline, design: .monospaced))
                        .focused($keyFocused)
                        .submitLabel(.go)
                        .onSubmit { submit() }
                }

                Button { showScanner = true } label: {
                    Label("扫码激活（自动填入地址和密钥）", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .disabled(license.isBusy)
            } else {
                field(title: "6 位配对短码", hint: "电脑后台「授权密钥 → 6位短码」生成，5 分钟内有效") {
                    TextField("000000", text: $pairCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .onChange(of: pairCode) { _, value in
                            pairCode = String(value.filter(\.isNumber).prefix(6))
                        }
                        .focused($keyFocused)
                }
            }

            if let message = license.errorMessage, !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: submit) {
                HStack(spacing: 8) {
                    if license.isBusy { ProgressView().tint(.white) }
                    Text(license.isBusy ? "激活中…" : "激活并进入")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.orange)
            .disabled(!canSubmit)

            Text("新手机激活后自动放行，电脑后台会弹窗、提示音并显示红点。停用密钥或封禁设备后，App 会在下一次校验时自动锁定。")
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    private func lockedCard(reason: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                Text(reason)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !license.maskedKey.isEmpty {
                Text("当前密钥：\(license.maskedKey)")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
            Button {
                Task { await license.retryVerification() }
            } label: {
                HStack(spacing: 8) {
                    if license.isBusy { ProgressView() }
                    Text("重新校验").frame(maxWidth: .infinity)
                }
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.orange)
            .disabled(license.isBusy)

            Button {
                license.enterKeyAgain()
            } label: {
                Text("重新激活").frame(maxWidth: .infinity).padding(.vertical, 11)
            }
            .buttonStyle(.bordered)

            Text("如果密钥已被停用或到期，请联系管理员在后台恢复或续期。")
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
        }
        .padding(18)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("授权数据只保存在你自己的电脑上")
            Text("同一 Wi-Fi 或 HTTPS 内网穿透均可使用")
        }
        .font(.caption2)
        .foregroundStyle(AppTheme.muted.opacity(0.8))
        .multilineTextAlignment(.center)
    }

    private func field<Content: View>(
        title: String,
        hint: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.muted)
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(AppTheme.secondaryCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text(hint)
                .font(.caption2)
                .foregroundStyle(AppTheme.muted.opacity(0.75))
        }
    }

    private func discoverServer() {
        guard !isDiscovering else { return }
        isDiscovering = true
        license.errorMessage = nil
        Task {
            let found = await ServerDiscovery.discover(preferredAddress: server)
            isDiscovering = false
            if let found {
                server = found
            } else {
                license.errorMessage = "没有找到授权电脑。请确认电脑上的授权服务正在运行、手机和电脑连同一个 Wi-Fi，或手动填写 http://电脑IP:8787。"
            }
        }
    }

    private func handleScannedCode(_ value: String) {
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "qixizhibo",
              components.host == "activate",
              let items = components.queryItems,
              let scannedServer = items.first(where: { $0.name == "server" })?.value,
              let scannedKey = items.first(where: { $0.name == "key" })?.value,
              !scannedServer.isEmpty, !scannedKey.isEmpty else {
            license.errorMessage = "这不是栖息智播的授权二维码，请扫描电脑后台生成的二维码"
            return
        }
        server = scannedServer
        key = scannedKey
        method = .key
        submit()
    }

    private func submit() {
        guard canSubmit else { return }
        let address = server
        // 127.0.0.1 / localhost 在手机上指手机自己，必然连不上，提前提示
        if let host = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host,
           ServerDiscovery.isLoopback(host) {
            license.errorMessage = "127.0.0.1 只在本机有效。请填电脑的局域网地址，例如 http://192.168.1.109:8787，或点「自动找电脑」。"
            return
        }
        Task {
            if method == .key {
                await license.activate(key: key, serverAddress: address)
            } else {
                await license.pair(code: pairCode, serverAddress: address)
            }
            if license.phase == .active {
                appState.backendBaseURLString = address.trimmingCharacters(in: .whitespacesAndNewlines)
                appState.startBackendEvents()
            }
        }
    }
}
