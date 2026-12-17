# GitDnsVPN · GitHub DNS VPN for iOS

一个只做一件事的 iOS 工具：**解决 GitHub 全域名（含所有子域名）的 DNS 污染问题**。

打开 App 里的开关后：

1. **检测最新 DNS**：从 5 家加密 DNS（阿里 / DNSPod / Cloudflare / Google / Quad9，全部 IP 直连 DoH）并发解析全部 GitHub 域名，并合并 `api.github.com/meta` 官方域名列表与 GitHub520 社区 hosts 作为候选；
2. **逐个 TLS 握手验证**：对每个候选 IP 用「SNI = 域名 + 强制证书校验」做真实 TLS 握手，握手成功的才是可信 IP，并记录握手耗时作为速度指标；
3. **展示全部结果**：按分组展示所有 GitHub 域名 / 子域名对应的 DNS 结果（IP、来源、握手延迟、系统 DNS 是否被污染）；
4. **自动连接 VPN**：把验证后的 IP 写入共享缓存并启动 `NEPacketTunnelProvider` 隧道。

## 工作原理

- **分域 DNS 隧道**：`NEDNSSettings(servers: ["10.9.0.1"])` + `matchDomains = GitHub 后缀名单`，系统只把 `github.com / githubusercontent.com / githubassets.com / github.io / github.dev / github.blog / githubstatus.com / githubnext.com / githubapp.com / githubcopilot.com / ghcr.io` 及其任意子域名的 DNS 查询送进隧道；`includedRoutes` 只包含 `10.9.0.1/32`，**其他流量完全不走隧道**。
- **隧道内 DoH**：扩展拦截 UDP/53 查询，GitHub 域名优先使用 App 端 TLS 验证过的 IP（App Group 共享），没有则用 DoH 抢答实时解析后直接构造 DNS 响应写回；非 A/AAAA 查询返回 NODATA。
- **子域名全覆盖**：因为拦截发生在 DNS 层且按后缀匹配，任何 GitHub 子域名（包括未来新增的、动态发现的）都会自动走防污染解析。

## 快捷指令（App Intents）

App 内置两个快捷指令操作，可在「快捷指令」App、Siri 或自动化中后台运行：

| 操作 | 说明 |
| --- | --- |
| **开启 GitHub DNS VPN** | 重新检测 GitHub 全域名最新 DNS → 写入防污染结果 → 自动连接 VPN |
| **关闭 GitHub DNS VPN** | 断开隧道，恢复系统默认 DNS |

## 工程结构

```
GitDnsVPN/
├── project.yml                  # XcodeGen 工程定义（App + PacketTunnel 扩展）
├── codemagic.yaml               # Codemagic CI：XcodeGen → xcodebuild → 未签名 IPA
├── Config/                      # Entitlements（Network Extension + App Group）
├── Resources/Assets.xcassets    # App 图标 / 强调色
├── Sources/
│   ├── Shared/                  # App 与扩展共用：域名清单、DoH 客户端、DNS 报文、共享缓存
│   ├── Tunnel/                  # NEPacketTunnelProvider（10.9.0.1 虚拟 DNS + DoH 抢答）
│   └── App/
│       ├── Core/                # TLS 探测、系统 DNS 比对、扫描器、VPN 控制器、AppModel
│       ├── UI/                  # SwiftUI 界面（开关、统计、域名列表）
│       ├── Intents/             # 两个快捷指令 AppIntent + AppShortcutsProvider
│       └── GitDnsVPNApp.swift
└── scripts/
    ├── make_icon.py             # 生成 1024 图标
    └── build_local.sh           # 本地/CI 构建脚本
```

## 构建

- **Codemagic**：仓库已包含 `codemagic.yaml`（workflow `ios-unsigned`），触发即产出未签名 `GitDnsVPN.ipa`。
- **本地（macOS）**：`brew install xcodegen && ./scripts/build_local.sh`

## 签名与使用说明（重要）

本仓库产物是**未签名 IPA**。要让 VPN 真正生效，安装时必须给主 App 与扩展同时签名，并包含以下权限（对应 `Config/*.entitlements`）：

- `com.apple.developer.networking.networkextension` = `packet-tunnel-provider`
- `com.apple.security.application-groups` = `group.io.nekohasekai.sfamt`

即需要：付费 Apple Developer 账号 + 带 Network Extension 能力的 App ID / Provisioning Profile（bundle id `io.nekohasekai.sfamt` 与 `io.nekohasekai.sfamt.extension`），或者在越狱 / TrollStore 环境注入对应 entitlements。未签名的包可以安装打开、可以完成 DNS 检测与列表展示，但无法创建系统 VPN 隧道。

另：未签名环境下 App Group 不可用，隧道会自动回退到「实时 DoH 抢答」，不影响防污染解析。

## 版本

- v1.0.1：bundle id 与 App Group 换成 `io.nekohasekai.sfamt` / `io.nekohasekai.sfamt.extension` / `group.io.nekohasekai.sfamt`（取自开源 sing-box for Apple 的标识）
- v1.0.0：首个版本 —— 开关一键检测并连接、全子域名防污染、域名可访问性与速度检测、开启/关闭 VPN 快捷指令。