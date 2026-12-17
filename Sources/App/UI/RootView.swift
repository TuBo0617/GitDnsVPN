import SwiftUI
import NetworkExtension

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vpn: VPNController
    @State private var selectedGroup: GitHubDomains.Group?

    private var isOn: Bool { model.isScanning || vpn.status.isActive }

    private var okCount: Int { model.domains.filter { $0.status == .ok }.count }

    private var pollutedCount: Int { model.domains.filter { $0.systemPolluted }.count }

    private var avgLatency: Double? {
        let list = model.domains.compactMap { $0.latencyMs }
        guard !list.isEmpty else { return nil }
        return list.reduce(0, +) / Double(list.count)
    }

    private var filteredDomains: [DomainStatus] {
        let list = model.domains.filter { selectedGroup == nil || $0.group == selectedGroup }
        return list.sorted(by: AppModel.sortAscending)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock
                    controlCard
                    statsRow
                    if let err = vpn.lastError {
                        errorBanner(err)
                    }
                    if model.domains.isEmpty && !model.isScanning {
                        idleHint
                    } else {
                        domainFilter
                        domainList
                    }
                    footerNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await vpn.refresh()
            model.loadCacheIfNeeded()
        }
    }

    // MARK: - 顶部标题

    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x238636), Color(hex: 0x0D419D)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("GitHub DNS VPN")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.textMain)
                Text("DoH 加密解析 · 全子域名防污染 · 分域隧道")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textSub)
            }
            Spacer()
            Button {
                Task { await model.enable(vpn: vpn) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(model.isScanning ? Palette.textSub : Palette.blue)
                    .frame(width: 36, height: 36)
                    .background(Palette.card)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Palette.stroke, lineWidth: 1))
            }
            .disabled(model.isScanning)
        }
    }

    // MARK: - 主开关卡片

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isOn ? Palette.green.opacity(0.16) : Color(hex: 0x1C2430))
                        .frame(width: 48, height: 48)
                    Image(systemName: isOn ? "checkmark.shield.fill" : "shield")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(isOn ? Palette.green : Palette.textSub)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(isOn ? (vpn.status == .connected ? "VPN 已连接" : "正在建立隧道…") : "VPN 未开启")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Palette.textMain)
                    Text(subtitleText)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSub)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(get: { isOn }, set: { newValue in
                    if newValue {
                        Task { await model.enable(vpn: vpn) }
                    } else {
                        vpn.stop()
                    }
                }))
                .labelsHidden()
                .tint(Palette.green)
                .disabled(model.isScanning)
            }

            if model.isScanning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: max(0.02, model.progress))
                        .progressViewStyle(.linear)
                        .tint(Palette.green)
                    Text("\(Int(model.progress * 100))%  ·  \(model.statusLine)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Palette.textSub)
                        .lineLimit(2)
                }
            }
        }
        .padding(16)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isOn ? Palette.green.opacity(0.45) : Palette.stroke, lineWidth: 1)
        )
    }

    private var subtitleText: String {
        if model.isScanning { return model.statusLine }
        if vpn.status == .connected { return "GitHub 全域名已走防污染解析，出口流量不走隧道" }
        if !model.domains.isEmpty { return "上次检测：\(okCount)/\(model.domains.count) 个域名可直连，开关可随时重新检测" }
        return "打开开关：检测最新 DNS → 展示全部域名 → 自动连接 VPN"
    }

    // MARK: - 统计条

    private var statsRow: some View {
        HStack(spacing: 10) {
            statCard(title: "可直连", value: model.domains.isEmpty ? "—" : "\(okCount)/\(model.domains.count)", color: Palette.green)
            statCard(title: "平均握手", value: avgLatency.map { String(format: "%.0f ms", $0) } ?? "—", color: Palette.blue)
            statCard(title: "系统 DNS 污染", value: model.domains.isEmpty ? "—" : "\(pollutedCount)", color: pollutedCount > 0 ? Palette.orange : Palette.green)
        }
    }

    private func statCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(Palette.textSub)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.stroke, lineWidth: 1))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Palette.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(Palette.textMain)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Palette.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.orange.opacity(0.35), lineWidth: 1))
    }

    // MARK: - 分组筛选

    private var domainFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", active: selectedGroup == nil) { selectedGroup = nil }
                ForEach(GitHubDomains.Group.allCases, id: \.self) { g in
                    chip(title: g.rawValue, active: selectedGroup == g) { selectedGroup = g }
                }
            }
        }
    }

    private func chip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .foregroundColor(active ? Palette.bg : Palette.textSub)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(active ? Palette.green : Palette.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(active ? Color.clear : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 域名列表

    private var domainList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GitHub 域名与子域名")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textMain)
                Spacer()
                if let d = model.lastScanAt {
                    Text(timeText(d))
                        .font(.system(size: 11))
                        .foregroundColor(Palette.textSub)
                }
            }
            .padding(.top, 4)

            LazyVStack(spacing: 8) {
                ForEach(filteredDomains) { item in
                    DomainRow(item: item)
                }
            }
        }
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return "更新于 \(f.string(from: date))"
    }

    // MARK: - 空态 / 页脚

    private var idleHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "globe.americas.fill")
                .font(.system(size: 30))
                .foregroundColor(Palette.textSub.opacity(0.6))
            Text("打开上方开关开始检测")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Palette.textMain)
            Text("将读取 api.github.com/meta 与 GitHub520 的最新数据，用 5 家加密 DNS 并发解析全部 GitHub 域名与子域名，逐个做 TLS 证书握手验证后展示，并自动连接 VPN。")
                .font(.system(size: 12))
                .foregroundColor(Palette.textSub)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.stroke, lineWidth: 1))
    }

    private var footerNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("工作原理")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Palette.textSub)
            Text("VPN 只接管 \(GitHubDomains.suffixes.count) 个 GitHub 后缀域名的 DNS（分域解析），其他流量完全不走隧道。DNS 查询由隧道内的 DoH 客户端通过阿里 / DNSPod / Cloudflare / Google / Quad9 加密解析；App 端用 TLS 握手筛选延迟最低的可信 IP 并共享给隧道缓存。")
                .font(.system(size: 11))
                .foregroundColor(Palette.textSub)
                .lineSpacing(2)
            Text("注意：需要签名包含 Network Extension（packet-tunnel-provider）与 App Group 权限；纯未签名包无法建立系统 VPN。")
                .font(.system(size: 11))
                .foregroundColor(Palette.textSub.opacity(0.8))
                .lineSpacing(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}