import SwiftUI

struct CommentRow: View {
    let comment: Comment
    var retryAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(comment.nickname).font(.subheadline.weight(.semibold))
                if comment.simulated {
                    StatusBadge(text: "模拟", color: AppTheme.orange)
                } else {
                    StatusBadge(text: "后端记录", color: AppTheme.muted)
                }
                if comment.blocked {
                    StatusBadge(text: "已拦截", color: .red)
                }
                Spacer()
            }
            Text(comment.content).font(.body)
            HStack {
                Text(comment.simulated ? "模拟事件 · 非真实平台互动" : comment.platform)
                Spacer()
                Text(comment.timestamp.unixMillisecondsDate, style: .time)
            }
            .font(.caption)
            .foregroundStyle(AppTheme.muted)
            if let reason = comment.blockedReason, !reason.isEmpty {
                Text("拦截原因：\(reason)").font(.caption).foregroundStyle(.red)
            }
            if let retryAction {
                Button("重试此评论的自动回复", action: retryAction)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.vertical, 4)
    }
}

struct ReplyRow: View {
    let reply: ReplyLog

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(reply.nickname ?? reply.userId ?? "未知用户")
                    .font(.subheadline.weight(.semibold))
                if reply.simulated == true {
                    StatusBadge(text: "模拟", color: AppTheme.orange)
                }
                StatusBadge(text: reply.status ?? "状态未知", color: reply.status == "sent" ? AppTheme.success : AppTheme.muted)
            }
            Text(reply.reply ?? "后端未提供回复文本").font(.body)
            if let trigger = reply.trigger, !trigger.isEmpty {
                Text("触发：\(trigger)").font(.caption).foregroundStyle(AppTheme.muted)
            }
            HStack {
                Text(reply.mode ?? reply.platform ?? "来源未知")
                Spacer()
                if let timestamp = reply.timestamp {
                    Text(timestamp.unixMillisecondsDate, style: .time)
                } else {
                    Text("时间未知")
                }
            }
            .font(.caption)
            .foregroundStyle(AppTheme.muted)
            if let reason = reply.reason, !reason.isEmpty {
                Text(reason).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }
}
