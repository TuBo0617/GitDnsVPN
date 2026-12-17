import Foundation
import Combine
import NetworkExtension

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var domains: [DomainStatus] = []
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var statusLine = ""
    @Published var lastScanAt: Date?

    private let scanner = DNSScanner()
    private let cacheKey = "cached_domain_statuses_v1"

    private init() {}

    func loadCacheIfNeeded() {
        guard domains.isEmpty else { return }
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let arr = try? JSONDecoder().decode([DomainStatus].self, from: data) {
            domains = arr
            lastScanAt = SharedStore.load()?.updatedAt
        }
    }

    private func saveCache(_ list: [DomainStatus]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    nonisolated static func sortAscending(_ a: DomainStatus, _ b: DomainStatus) -> Bool {
        if a.group.rank != b.group.rank { return a.group.rank < b.group.rank }
        return a.domain < b.domain
    }

    /// 完整流程：获取最新域名清单 → 加密 DNS 解析 → TLS 验证 → 写入共享缓存 → 自动连接 VPN
    func enable(vpn: VPNController) async {
        guard !isScanning else { return }
        isScanning = true
        progress = 0
        statusLine = "正在获取 GitHub 全域名清单…"
        vpn.lastError = nil

        let sc = scanner
        let seeds = await sc.domainList()
        let community = await sc.fetchCommunityHosts()
        let total = seeds.count
        statusLine = "正在解析 \(total) 个域名…"

        var results: [DomainStatus] = []
        let batchSize = 6
        var index = 0
        while index < total {
            let chunk = Array(seeds[index..<min(index + batchSize, total)])
            let partial = await withTaskGroup(of: DomainStatus.self) { group -> [DomainStatus] in
                for item in chunk {
                    group.addTask {
                        await sc.scan(item, community: community)
                    }
                }
                var out: [DomainStatus] = []
                for await r in group { out.append(r) }
                return out
            }
            results.append(contentsOf: partial)
            index += batchSize
            domains = results.sorted(by: AppModel.sortAscending)
            progress = Double(results.count) / Double(max(total, 1))
            statusLine = "已完成 \(results.count)/\(total)：DoH 加密解析 + TLS 证书握手验证"
        }

        lastScanAt = Date()
        progress = 1
        let ok = results.filter { $0.status == .ok }.count
        statusLine = "检测完成：\(ok)/\(total) 个域名通过 TLS 验证"

        // 写入共享缓存（PacketTunnel 扩展优先使用这些已验证 IP）
        var entries: [String: VerifiedEntry] = [:]
        for d in results where d.status == .ok {
            if let ip = d.bestIP {
                entries[d.domain] = VerifiedEntry(ipv4: [ip], ipv6: [], preferred: ip, latencyMs: d.latencyMs, provider: d.provider)
            }
        }
        SharedStore.save(VerifiedDNSMap(updatedAt: Date(), entries: entries, suffixes: GitHubDomains.suffixes))
        saveCache(results)
        isScanning = false

        // 自动连接 VPN
        do {
            try await vpn.start()
        } catch {
            vpn.lastError = "VPN 启动失败：\(error.localizedDescription)"
        }
    }
}

/// 快捷指令与 UI 共用的动作封装
enum VPNActions {
    @MainActor
    static func enable() async -> String {
        let model = AppModel.shared
        let vpn = VPNController.shared
        await model.enable(vpn: vpn)
        if let err = vpn.lastError {
            return "DNS 检测完成，但 VPN 启动失败：\(err)"
        }
        let total = model.domains.count
        let ok = model.domains.filter { $0.status == .ok }.count
        return "已检测 \(total) 个 GitHub 域名，\(ok) 个通过 TLS 验证，VPN 正在连接"
    }

    @MainActor
    static func disable() async -> String {
        VPNController.shared.stop()
        return "GitHub DNS VPN 已关闭"
    }
}