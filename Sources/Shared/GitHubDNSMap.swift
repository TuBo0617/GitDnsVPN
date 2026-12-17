import Foundation

/// 单个域名的已验证 DNS 结果（App 端 TLS 握手验证后写入，隧道扩展读取）
struct VerifiedEntry: Codable, Hashable, Sendable {
    var ipv4: [String]
    var ipv6: [String] = []
    var preferred: String?
    var latencyMs: Double?
    var provider: String?
}

/// 全量 GitHub 域名 -> 可信 IP 的映射表
struct VerifiedDNSMap: Codable, Sendable {
    var updatedAt: Date
    var entries: [String: VerifiedEntry]
    var suffixes: [String]

    var isFresh: Bool { Date().timeIntervalSince(updatedAt) < 12 * 3600 }

    func entry(for name: String) -> VerifiedEntry? {
        entries[name.lowercased()]
    }
}

/// App 与 PacketTunnel 扩展共享存储（App Group）。
/// 未签名侧载时拿不到 App Group 容器：save/load 退化为本地 UserDefaults，
/// 隧道会自动回退到"实时 DoH 抢答"，功能不受影响。
enum SharedStore {
    static let appGroupID = "group.io.github.tubo0617.gitdnsvpn"
    private static let mapKey = "verified_dns_map_v1"

    private static var sharedDefaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil else { return nil }
        return UserDefaults(suiteName: appGroupID)
    }

    static func save(_ map: VerifiedDNSMap) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        if let d = sharedDefaults {
            d.set(data, forKey: mapKey)
            d.synchronize()
        } else {
            UserDefaults.standard.set(data, forKey: mapKey)
        }
    }

    static func load() -> VerifiedDNSMap? {
        let data = sharedDefaults?.data(forKey: mapKey) ?? UserDefaults.standard.data(forKey: mapKey)
        guard let data else { return nil }
        return try? JSONDecoder().decode(VerifiedDNSMap.self, from: data)
    }
}