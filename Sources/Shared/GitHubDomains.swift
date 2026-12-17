import Foundation

/// GitHub 全域域名清单 + 隧道拦截后缀
enum GitHubDomains {
    /// DNS 后缀名单：凡是以这些后缀结尾的域名（含任意层级子域名）都会被 VPN 隧道接管
    /// 并通过 DoH 加密解析，从根源上绕开被污染的本地 DNS。
    static let suffixes: [String] = [
        "github.com",
        "githubusercontent.com",
        "githubassets.com",
        "github.io",
        "github.dev",
        "github.blog",
        "githubstatus.com",
        "githubnext.com",
        "githubapp.com",
        "githubcopilot.com",
        "ghcr.io"
    ]

    enum Group: String, CaseIterable, Codable, Sendable {
        case core = "核心站点"
        case api = "API / 开发"
        case raw = "Raw / 资源"
        case pages = "Pages / 静态"
        case pkg = "包与镜像"
        case other = "其他服务"

        var rank: Int {
            switch self {
            case .core: return 0
            case .api: return 1
            case .raw: return 2
            case .pages: return 3
            case .pkg: return 4
            case .other: return 5
            }
        }
    }

    struct Seed: Hashable, Codable, Sendable {
        let domain: String
        let group: Group
    }

    /// 内置种子清单（App 首次扫描即可离线使用；运行时还会合并 api.github.com/meta 返回的官方域名）
    static let seeds: [Seed] = [
        // 核心站点
        Seed(domain: "github.com", group: .core),
        Seed(domain: "www.github.com", group: .core),
        Seed(domain: "gist.github.com", group: .core),
        Seed(domain: "docs.github.com", group: .core),
        Seed(domain: "support.github.com", group: .core),
        Seed(domain: "education.github.com", group: .core),
        Seed(domain: "desktop.github.com", group: .core),
        Seed(domain: "github.blog", group: .core),
        Seed(domain: "githubstatus.com", group: .core),
        // API / 开发
        Seed(domain: "api.github.com", group: .api),
        Seed(domain: "codeload.github.com", group: .api),
        Seed(domain: "api.githubcopilot.com", group: .api),
        Seed(domain: "collector.github.com", group: .api),
        Seed(domain: "github.dev", group: .api),
        // Raw / 静态资源
        Seed(domain: "raw.githubusercontent.com", group: .raw),
        Seed(domain: "objects.githubusercontent.com", group: .raw),
        Seed(domain: "release-assets.githubusercontent.com", group: .raw),
        Seed(domain: "private-user-images.githubusercontent.com", group: .raw),
        Seed(domain: "user-images.githubusercontent.com", group: .raw),
        Seed(domain: "avatars.githubusercontent.com", group: .raw),
        Seed(domain: "camo.githubusercontent.com", group: .raw),
        Seed(domain: "media.githubusercontent.com", group: .raw),
        Seed(domain: "gist.githubusercontent.com", group: .raw),
        Seed(domain: "cloud.githubusercontent.com", group: .raw),
        Seed(domain: "copilot-proxy.githubusercontent.com", group: .raw),
        Seed(domain: "raw.github.com", group: .raw),
        Seed(domain: "github.githubassets.com", group: .raw),
        // Pages / 静态站点
        Seed(domain: "github.io", group: .pages),
        Seed(domain: "pages.github.com", group: .pages),
        // 包与镜像
        Seed(domain: "ghcr.io", group: .pkg),
        Seed(domain: "npm.pkg.github.com", group: .pkg),
        Seed(domain: "maven.pkg.github.com", group: .pkg),
        Seed(domain: "nuget.pkg.github.com", group: .pkg),
        Seed(domain: "docker.pkg.github.com", group: .pkg),
        Seed(domain: "rubygems.pkg.github.com", group: .pkg),
        // 其他
        Seed(domain: "githubnext.com", group: .other),
        Seed(domain: "githubapp.com", group: .other)
    ]

    /// 判断域名是否属于 GitHub 体系（含任意子域名）
    static func isGitHubDomain(_ name: String) -> Bool {
        let n = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !n.isEmpty else { return false }
        for suffix in suffixes {
            if n == suffix || n.hasSuffix("." + suffix) { return true }
        }
        return false
    }

    /// 为动态发现的域名（来自 api.github.com/meta）猜测分组
    static func guessGroup(_ domain: String) -> Group {
        let d = domain.lowercased()
        if d.hasPrefix("api.") || d.contains("codeload") || d.contains("copilot") && d.hasPrefix("api.") { return .api }
        if d.contains("pkg.") || d == "ghcr.io" || d.contains("npm.") || d.contains("maven.") || d.contains("nuget.") || d.contains("docker.") { return .pkg }
        if d.contains("githubusercontent") || d.contains("githubassets") || d.contains("raw.") || d.contains("assets") || d.contains("avatars") || d.contains("camo") || d.contains("media") { return .raw }
        if d.hasSuffix(".github.io") || d == "github.io" || d.contains("pages.") { return .pages }
        if d == "github.com" || d.hasPrefix("www.") || d.contains("gist.") || d.contains("docs.") || d.contains("support.") || d.contains("education.") || d.contains("desktop.") || d == "github.blog" || d == "githubstatus.com" { return .core }
        return .other
    }
}