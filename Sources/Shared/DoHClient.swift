import Foundation
import Darwin

/// DoH（DNS over HTTPS）服务提供方。全部使用 IP 直连端点，避免"解析 DoH 域名本身又被污染"的循环依赖。
enum DoHProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case alidns
    case dnspod
    case cloudflare
    case google
    case quad9

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alidns: return "阿里DNS"
        case .dnspod: return "DNSPod"
        case .cloudflare: return "Cloudflare"
        case .google: return "Google"
        case .quad9: return "Quad9"
        }
    }

    /// JSON API 端点（均支持 `Accept: application/dns-json`）
    var endpoint: String {
        switch self {
        case .alidns: return "https://223.5.5.5/resolve"
        case .dnspod: return "https://1.12.12.12/dns-query"
        case .cloudflare: return "https://1.1.1.1/dns-query"
        case .google: return "https://8.8.8.8/resolve"
        case .quad9: return "https://9.9.9.9/dns-query"
        }
    }
}

struct DoHAnswer: Sendable {
    let provider: DoHProvider
    let addresses: [String]
}

enum DoHError: Error {
    case badURL
    case badResponse
    case status(Int)
    case noAnswer
}

enum DoHClient {
    private struct JSONResponse: Decodable {
        struct Answer: Decodable {
            let name: String?
            let type: Int?
            let TTL: Int?
            let data: String?
        }
        let Status: Int?
        let Answer: [Answer]?
    }

    static func isIPv4(_ s: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, s, &addr) == 1
    }

    static func isIPv6(_ s: String) -> Bool {
        var addr = in6_addr()
        return inet_pton(AF_INET6, s, &addr) == 1
    }

    /// 通过指定 DoH 服务解析 A / AAAA 记录
    static func resolve(name: String, type: String, provider: DoHProvider, session: URLSession) async throws -> [String] {
        var comps = URLComponents(string: provider.endpoint)
        comps?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "type", value: type)
        ]
        guard let url = comps?.url else { throw DoHError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 5
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw DoHError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw DoHError.status(http.statusCode) }
        let decoded = try JSONDecoder().decode(JSONResponse.self, from: data)
        if let status = decoded.Status, status != 0 { throw DoHError.status(status) }
        let wanted = type.uppercased() == "AAAA" ? 28 : 1
        var out: [String] = []
        var seen = Set<String>()
        for a in decoded.Answer ?? [] {
            guard a.type == wanted, let d = a.data else { continue }
            let valid = wanted == 1 ? isIPv4(d) : isIPv6(d)
            guard valid, seen.insert(d).inserted else { continue }
            out.append(d)
        }
        if out.isEmpty { throw DoHError.noAnswer }
        return out
    }

    /// 并发请求所有 DoH 服务，返回最先成功且非空的结果（抢答模式，最适合隧道内低延迟场景）
    static func raceFirst(name: String, type: String, providers: [DoHProvider] = DoHProvider.allCases, session: URLSession) async -> DoHAnswer? {
        await withTaskGroup(of: DoHAnswer?.self) { group -> DoHAnswer? in
            for p in providers {
                group.addTask {
                    guard let ips = try? await resolve(name: name, type: type, provider: p, session: session), !ips.isEmpty else { return nil }
                    return DoHAnswer(provider: p, addresses: ips)
                }
            }
            for await result in group {
                if let r = result {
                    group.cancelAll()
                    return r
                }
            }
            return nil
        }
    }

    /// 并发请求所有 DoH 服务，汇总全部成功结果（用于 App 端搜集尽可能多的候选 IP）
    static func queryAll(name: String, type: String, providers: [DoHProvider] = DoHProvider.allCases, session: URLSession) async -> [DoHAnswer] {
        await withTaskGroup(of: DoHAnswer?.self) { group in
            for p in providers {
                group.addTask {
                    guard let ips = try? await resolve(name: name, type: type, provider: p, session: session), !ips.isEmpty else { return nil }
                    return DoHAnswer(provider: p, addresses: ips)
                }
            }
            var out: [DoHAnswer] = []
            for await r in group {
                if let r { out.append(r) }
            }
            return out
        }
    }
}