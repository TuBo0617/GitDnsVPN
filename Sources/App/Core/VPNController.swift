import Foundation
import NetworkExtension
import Combine

enum VPNConfig {
    static let providerBundleID = "io.github.tubo0617.gitdnsvpn.tunnel"
}

extension NEVPNStatus {
    var isActive: Bool {
        self == .connected || self == .connecting || self == .reasserting
    }

    var label: String {
        switch self {
        case .connected: return "已连接"
        case .connecting: return "正在连接…"
        case .disconnecting: return "正在断开…"
        case .disconnected: return "未开启"
        case .invalid: return "未配置"
        case .reasserting: return "正在重连…"
        @unknown default: return "未知状态"
        }
    }
}

/// 管理 NETunnelProviderManager 的创建、连接、断开与状态监听
@MainActor
final class VPNController: ObservableObject {
    static let shared = VPNController()

    @Published var status: NEVPNStatus = .invalid
    @Published var lastError: String?
    @Published var isBusy = false

    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let conn = note.object as? NEVPNConnection else { return }
            let s = conn.status
            Task { @MainActor [weak self] in
                self?.status = s
            }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 读取系统里已有的隧道配置与状态
    func refresh() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let m = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == VPNConfig.providerBundleID }) ?? managers.first {
                manager = m
                status = m.connection.status
            } else {
                status = .disconnected
            }
        } catch {
            lastError = "读取 VPN 配置失败：\(error.localizedDescription)"
        }
    }

    private func makeManager() async throws -> NETunnelProviderManager {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let m = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == VPNConfig.providerBundleID })
            ?? NETunnelProviderManager()

        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = VPNConfig.providerBundleID
        proto.serverAddress = "GitHub DNS (DoH)"
        proto.providerConfiguration = ["suffixes": GitHubDomains.suffixes]
        m.protocolConfiguration = proto
        m.localizedDescription = "GitHub DNS VPN"
        m.isEnabled = true
        m.isOnDemandEnabled = false
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        return m
    }

    /// 创建/更新隧道配置并连接
    func start() async throws {
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        let m = try await makeManager()
        manager = m
        try m.connection.startVPNTunnel()
        status = m.connection.status
    }

    /// 断开隧道
    func stop() {
        lastError = nil
        if let m = manager {
            m.connection.stopVPNTunnel()
            status = m.connection.status
            return
        }
        Task {
            let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
            managers.first?.connection.stopVPNTunnel()
            await refresh()
        }
    }
}