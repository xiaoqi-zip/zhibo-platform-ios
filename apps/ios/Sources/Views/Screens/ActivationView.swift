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

/// 首次激活 / 被锁定时的全屏门禁页
struct ActivationGateView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var license: LicenseService
    @State private var key = ""
    @State private var server = ""
    @FocusState private var keyFocused: Bool

    private var lockedReason: String? {
        if case .locked(let reason) = license.phase { return reason }
        return nil
    }

    var body: some View {
        ZStack {
            AppTheme.navy.ignoresSafeArea()
            radialGlow
            ScrollView {
                VStack(spacing: 22) {
                    header
                    if let reason = lockedReason {
                        lockedCard(reason: reason)
                    } else {
                        activationCard
                    }
                    footer
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 40)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if server.isEmpty {
                server = license.savedServerAddress.isEmpty
                    ? appState.backendBaseURLString
                    : license.savedServerAddress
            }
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
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.orange, Color(red: 0.98, green: 0.30, blue: 0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 68, height: 68)
                    .shadow(color: AppTheme.orange.opacity(0.45), radius: 18, y: 8)
                Image(systemName: "video.badge.waveform.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text("栖息智播")
                .font(.title2.weight(.bold))
            Text(lockedReason == nil ? "首次使用请输入授权密钥" : "授权已失效")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
        }
        .padding(.bottom, 4)
    }

    private var activationCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            field(title: "授权服务器地址", hint: "填电脑端服务的局域网地址，例如 http://192.168.1.10:8787") {
                TextField("http://192.168.1.10:8787", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.subheadline, design: .monospaced))
            }

            field(title: "授权密钥", hint: "在电脑管理后台生成，形如 QXZB-XXXX-XXXX-XXXX-XXXX") {
                TextField("QXZB-XXXX-XXXX-XXXX-XXXX", text: $key)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .font(.system(.subheadline, design: .monospaced))
                    .focused($keyFocused)
                    .submitLabel(.go)
                    .onSubmit { submit() }
            }

            if let message = license.errorMessage, !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: submit) {
                HStack(spacing: 8) {
                    if license.isBusy {
                        ProgressView().tint(.white)
                    }
                    Text(license.isBusy ? "激活中…" : "激活并进入")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.orange)
            .disabled(license.isBusy || key.trimmingCharacters(in: .whitespaces).isEmpty)

            Text("激活后会把这台手机绑定到该密钥，可在后台看到设备与在线状态。管理员停用密钥或封禁设备后，App 会在下一次校验时自动锁定。")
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
                Text("重新输入密钥").frame(maxWidth: .infinity).padding(.vertical, 11)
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
            Text("密钥由你电脑上的管理后台生成")
            Text("手机与电脑需连接同一 Wi-Fi")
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

    private func submit() {
        guard !license.isBusy else { return }
        let address = server
        Task {
            await license.activate(key: key, serverAddress: address)
            if license.phase == .active {
                let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
                if appState.backendBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    appState.backendBaseURLString = trimmed
                }
                appState.startBackendEvents()
            }
        }
    }
}
