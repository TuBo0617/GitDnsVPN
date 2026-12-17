import AppIntents
import Foundation

/// 快捷指令操作 1：开启 GitHub DNS VPN
/// 完整执行「检测最新 DNS → 展示全部域名结果 → 自动连接 VPN」，可在快捷指令 / 自动化中后台运行
struct EnableGitHubDNSVPNIntent: AppIntent {
    static var title: LocalizedStringResource = "开启 GitHub DNS VPN"
    static var description: IntentDescription? = IntentDescription(
        "重新检测 GitHub 全域名与子域名的最新 DNS，做 TLS 验证并写入防污染结果，然后自动连接 VPN。",
        categoryName: "GitHub DNS")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VPNActions.enable()
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// 快捷指令操作 2：关闭 GitHub DNS VPN
struct DisableGitHubDNSVPNIntent: AppIntent {
    static var title: LocalizedStringResource = "关闭 GitHub DNS VPN"
    static var description: IntentDescription? = IntentDescription(
        "断开 GitHub DNS VPN 隧道，系统恢复使用默认 DNS。",
        categoryName: "GitHub DNS")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VPNActions.disable()
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// 在「快捷指令」App 与 Siri 中暴露的快捷操作
struct GitHubDNSAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: EnableGitHubDNSVPNIntent(),
                    phrases: ["用 \(.applicationName) 开启 GitHub DNS",
                              "让 \(.applicationName) 打开 GitHub 加速"],
                    shortTitle: "开启 VPN",
                    systemImageName: "shield.lefthalf.filled")
        AppShortcut(intent: DisableGitHubDNSVPNIntent(),
                    phrases: ["用 \(.applicationName) 关闭 GitHub DNS"],
                    shortTitle: "关闭 VPN",
                    systemImageName: "shield.slash")
    }
}