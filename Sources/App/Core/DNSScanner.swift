import Foundation

/// 单个 GitHub 域名的检测结果
struct DomainStatus: Identifiable, Codable, Hashable, Sendable {
    enum Status: String, Codable, Sendable {
        case ok
        case timeout
        case unresolved

        var label: String {
            switch self {
            case .ok: return "可直连"
            case .timeout: return "握手失败"
            case .unresolved: return "解析失败"
            }
        }
    }

    var id: String { domain }
    let domain: String
    let group: GitHubDomains.Group
    let systemIP: String?
    let resolvedIPs: [String]
    let bestIP: String?
    let latencyMs: Double?
    let status: Status
    let provider: String?
    let systemPolluted: Bool
}

/// 域名扫描器：获取全量域名清单 → 并发 DoH 解析 → TLS 握手验证 → 选最优 IP
struct DNSScanner {
    let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    // MARK: - 域名清单

    /// 拉取 api.github.com/meta 中的官方域名列表（需要当前网络能访问 GitHub API，失败则忽略）
    func fetchMetaDomains() async -> [String] {
        guard let url = URL(string: "https://api.github.com/meta") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let domains = obj["domains"] as? [String] else { return [] }
        return domains
    }

    /// 合并内置清单 + 官方 meta 域名，去重
    func domainList() async -> [GitHubDomains.Seed] {
        var list = GitHubDomains.seeds
        var known = Set(list.map { $0.domain.lowercased() })
        let extra = await fetchMetaDomains()
        for raw in extra {
            let d = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !d.isEmpty, !known.contains(d), GitHubDomains.isGitHubDomain(d) else { continue }
            known.insert(d)
            list.append(GitHubDomains.Seed(domain: d, group: GitHubDomains.guessGroup(d)))
        }
        return list
    }

    /// 拉取社区维护的 GitHub520 最新 hosts 作为额外候选 IP 来源（走 jsDelivr CDN，国内可直连）
    func fetchCommunityHosts() async -> [String: [String]] {
        guard let url = URL(string: "https://cdn.jsdelivr.net/gh/521xueweihan/GitHub520@main/hosts") else { return [:] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else { return [:] }

        var map: [String: [String]] = [:]
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let trimmed = String(line).trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let ip = String(parts[0])
            guard DoHClient.isIPv4(ip) else { continue }
            for d in parts.dropFirst() {
                let domain = String(d).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                guard GitHubDomains.isGitHubDomain(domain) else { continue }
                var ips = map[domain] ?? []
                if !ips.contains(ip) { ips.append(ip) }
                map[domain] = ips
            }
        }
        return map
    }

    // MARK: - 单域名扫描

    func scan(_ item: GitHubDomains.Seed, community: [String: [String]]) async -> DomainStatus {
        let domain = item.domain

        async let systemTask = SystemDNS.resolveIPv4(domain)
        let answers = await DoHClient.queryAll(name: domain, type: "A", providers: DoHProvider.allCases, session: session)
        let sysIPs = await systemTask

        // 汇总候选 IP（DoH 各家结果 + 社区 hosts）
        var candidates: [(ip: String, provider: String)] = []
        var seen = Set<String>()
        for ans in answers {
            for ip in ans.addresses where seen.insert(ip).inserted {
                candidates.append((ip: ip, provider: ans.provider.title))
            }
        }
        for ip in (community[domain] ?? []) where seen.insert(ip).inserted {
            candidates.append((ip: ip, provider: "GitHub520"))
        }

        // 对前 4 个候选 IP 做 TLS 握手验证（过多候选只会拉长长尾）
        let probeTargets = Array(candidates.prefix(4))
        var probes: [ProbeResult] = []
        await withTaskGroup(of: ProbeResult.self) { group in
            for c in probeTargets {
                group.addTask {
                    await TLSProbe.probe(ip: c.ip, port: 443, sni: domain, timeout: 4)
                }
            }
            for await p in group { probes.append(p) }
        }

        let good = probes.filter { $0.ok }.sorted { ($0.latencyMs ?? 99999) < ($1.latencyMs ?? 99999) }
        let best = good.first
        let providerOfBest = best.flatMap { b in candidates.first(where: { $0.ip == b.ip })?.provider }
        let goodSet = Set(good.map { $0.ip })
        let polluted = !sysIPs.isEmpty && !sysIPs.contains(where: { goodSet.contains($0) })

        let status: DomainStatus.Status
        if best != nil {
            status = .ok
        } else if candidates.isEmpty {
            status = .unresolved
        } else {
            status = .timeout
        }

        return DomainStatus(
            domain: domain,
            group: item.group,
            systemIP: sysIPs.first,
            resolvedIPs: candidates.map { $0.ip },
            bestIP: best?.ip,
            latencyMs: best?.latencyMs,
            status: status,
            provider: providerOfBest,
            systemPolluted: polluted
        )
    }
}