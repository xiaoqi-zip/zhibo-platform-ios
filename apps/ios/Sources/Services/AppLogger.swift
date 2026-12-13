import Darwin
import Foundation

/// 轻量文件日志 + 崩溃记录。日志写入 Documents/logs/app.log（滚动保留两份），
/// 崩溃信息写入 crash.log，供「日志导出」功能分享。
final class AppLogger {
    static let shared = AppLogger()

    private let queue = DispatchQueue(label: "com.qicheng.zhibo.logger", qos: .utility)
    private let dateFormatter: DateFormatter
    private let maxFileBytes: Int64 = 512 * 1024
    private(set) var logFileURL: URL
    private(set) var crashFileURL: URL
    private var handle: FileHandle?

    /// 供 C 信号处理函数写入的文件描述符，安装崩溃处理器时打开。
    private static var crashFd: Int32 = -1

    private init() {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        df.locale = Locale(identifier: "en_US_POSIX")
        self.dateFormatter = df

        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logsDir = docs.appendingPathComponent("logs", isDirectory: true)
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
        self.logFileURL = logsDir.appendingPathComponent("app.log")
        self.crashFileURL = logsDir.appendingPathComponent("crash.log")
        openLogFile()
        info("日志模块已初始化")
    }

    // MARK: - 日志写入

    private func openLogFile() {
        let fm = FileManager.default
        if fm.fileExists(atPath: logFileURL.path),
           let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
           let size = attrs[.size] as? Int64, size > maxFileBytes {
            let old = logFileURL.deletingLastPathComponent().appendingPathComponent("app.1.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: logFileURL, to: old)
        }
        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(atPath: logFileURL.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: logFileURL)
        try? handle?.seekToEnd()
    }

    func info(_ message: String) { write("INFO", message) }
    func warn(_ message: String) { write("WARN", message) }
    func error(_ message: String) { write("ERROR", message) }

    private func write(_ level: String, _ message: String) {
        let ts = dateFormatter.string(from: Date())
        let line = "[\(ts)] [\(level)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        queue.async { [weak self] in
            guard let self, let h = self.handle else { return }
            do { try h.write(contentsOf: data) } catch { /* 写盘失败不阻塞主流程 */ }
        }
    }

    func flush() {
        queue.sync { try? self.handle?.synchronize() }
    }

    // MARK: - 崩溃记录

    /// 在应用启动时调用一次。失败不抛错，避免影响启动。
    func installCrashHandler() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: crashFileURL.path) {
            fm.createFile(atPath: crashFileURL.path, contents: nil)
        }
        AppLogger.crashFd = open(crashFileURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)

        NSSetUncaughtExceptionHandler { exception in
            AppLogger.shared.handleUncaughtException(exception)
        }

        let signals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP]
        for sig in signals {
            signal(sig) { code in
                AppLogger.handleSignal(code)
            }
        }
    }

    private func handleUncaughtException(_ exception: NSException) {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let ts = df.string(from: Date())
        var report = "===== 未捕获异常 \(ts) =====\n"
        report += "名称: \(exception.name.rawValue)\n"
        report += "原因: \(exception.reason ?? "(无)")\n"
        report += "调用栈:\n"
        for line in exception.callStackSymbols {
            report += "  \(line)\n"
        }
        report += "\n"
        if let data = report.data(using: .utf8), let h = try? FileHandle(forWritingTo: crashFileURL) {
            try? h.seekToEnd()
            try? h.write(contentsOf: data)
            try? h.close()
        }
    }

    /// 信号处理：仅做最低限度的同步写入，避免在不安全上下文分配内存。
    static func handleSignal(_ sig: Int32) {
        guard crashFd >= 0 else { return }
        let message = "===== 致命信号 \(sig) =====\n"
        message.withCString { ptr in
            _ = Darwin.write(crashFd, ptr, message.utf8.count)
        }
    }

    /// 是否存在上次遗留的崩溃日志。
    var hasCrashLog: Bool {
        guard FileManager.default.fileExists(atPath: crashFileURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: crashFileURL.path),
              let size = attrs[.size] as? Int64 else { return false }
        return size > 0
    }

    func clearCrashLog() {
        try? FileManager.default.removeItem(at: crashFileURL)
    }
}
