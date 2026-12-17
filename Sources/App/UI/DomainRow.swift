import SwiftUI

/// 单个 GitHub 域名的检测结果行
struct DomainRow: View {
    let item: DomainStatus

    private var statusColor: Color {
        switch item.status {
        case .ok: return Palette.green
        case .timeout: return Palette.red
        case .unresolved: return Palette.orange
        }
    }

    private func latencyColor(_ ms: Double) -> Color {
        if ms < 250 { return Palette.green }
        if ms < 600 { return Palette.blue }
        if ms < 1200 { return Palette.orange }
        return Palette.red
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.domain)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(Palette.textMain)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                HStack(spacing: 5) {
                    if let ip = item.bestIP {
                        Text(ip)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Palette.blue)
                    } else {
                        Text(item.status.label)
                            .font(.system(size: 11))
                            .foregroundColor(statusColor)
                    }
                    if let p = item.provider {
                        Text("· \(p)")
                            .font(.system(size: 11))
                            .foregroundColor(Palette.textSub)
                    }
                    if item.systemPolluted {
                        Text("· 系统DNS已污染")
                            .font(.system(size: 11))
                            .foregroundColor(Palette.orange)
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let ms = item.latencyMs {
                Text(String(format: "%.0f ms", ms))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(latencyColor(ms))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(latencyColor(ms).opacity(0.12))
                    .clipShape(Capsule())
            } else {
                Image(systemName: item.status == .ok ? "checkmark.circle" : "xmark.octagon.fill")
                    .foregroundColor(statusColor)
                    .font(.system(size: 14))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(item.status == .ok ? Palette.stroke : Palette.red.opacity(0.35), lineWidth: 1)
        )
    }
}