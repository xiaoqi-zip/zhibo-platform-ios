import SwiftUI

/// 应用锁覆盖层：口令输入 + Face ID。
struct LockOverlayView: View {
    @EnvironmentObject private var lock: LockState
    @State private var code = ""
    @State private var tryingBiometric = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            AppTheme.navy.ignoresSafeArea()
            VStack(spacing: 28) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(AppTheme.orange)
                Text("知栖智播已锁定")
                    .font(.title3.weight(.semibold))
                Text("请输入应用口令或使用 Face ID 解锁")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                SecureField("应用口令", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 240)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { tryUnlock() }

                Button {
                    tryUnlock()
                } label: {
                    Text("解锁").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: 240)
                .disabled(code.isEmpty)

                if lock.biometryAvailable && lock.faceIDEnabled {
                    Button {
                        Task { tryingBiometric = true; _ = await lock.tryBiometricUnlock(); tryingBiometric = false }
                    } label: {
                        Label(tryingBiometric ? "识别中…" : "使用 Face ID", systemImage: "faceid")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: 240)
                    .disabled(tryingBiometric)
                }

                if let error = lock.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(32)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 20))
            .padding(24)
        }
        .onAppear {
            code = ""
            focused = true
            if lock.biometryAvailable && lock.faceIDEnabled {
                Task { _ = await lock.tryBiometricUnlock() }
            }
        }
    }

    private func tryUnlock() {
        if lock.unlock(with: code) {
            code = ""
        } else {
            code = ""
        }
    }
}

/// 设置 → 应用密码锁配置页。
struct AppLockSetupView: View {
    @EnvironmentObject private var lock: LockState
    @State private var newCode = ""
    @State private var confirmCode = ""
    @State private var oldCode = ""
    @State private var message: String?

    var body: some View {
        Form {
            if !lock.hasPasscode {
                Section("设置应用口令") {
                    SecureField("新口令（至少 4 位）", text: $newCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    SecureField("再次输入", text: $confirmCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    Button("设置口令") { setPasscode() }
                        .disabled(newCode.isEmpty || newCode != confirmCode)
                }
            } else {
                Section("修改口令") {
                    SecureField("原口令", text: $oldCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    SecureField("新口令（至少 4 位）", text: $newCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    SecureField("再次输入新口令", text: $confirmCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    Button("修改口令") { changePasscode() }
                        .disabled(oldCode.isEmpty || newCode.isEmpty || newCode != confirmCode)
                }

                Section("关闭口令") {
                    SecureField("输入当前口令确认关闭", text: $oldCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                    Button(role: .destructive) {
                        if lock.removePasscode(oldCode) {
                            message = "已关闭应用口令。"
                            oldCode = ""
                        }
                    } label: { Text("关闭应用口令") }
                    .disabled(oldCode.isEmpty)
                }

                Section("解锁方式") {
                    Toggle("Face ID 解锁", isOn: $lock.faceIDEnabled)
                        .disabled(!lock.biometryAvailable)
                    if !lock.biometryAvailable {
                        Text("当前设备未设置生物识别，无法启用 Face ID 解锁。")
                            .font(.footnote).foregroundStyle(AppTheme.muted)
                    }
                    Toggle("进入后台自动上锁", isOn: $lock.autoLockOnBackground)
                }
            }

            if let message {
                Section { Text(message).foregroundStyle(AppTheme.success) }
            }
            if let error = lock.lastError {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("应用密码锁")
    }

    private func setPasscode() {
        if lock.setPasscode(newCode) {
            message = "应用口令已设置。"
            newCode = ""; confirmCode = ""
        }
    }

    private func changePasscode() {
        if lock.changePasscode(from: oldCode, to: newCode) {
            message = "应用口令已修改。"
            oldCode = ""; newCode = ""; confirmCode = ""
        }
    }
}
