import Foundation
import NetworkExtension
import Darwin

/// 只接管 GitHub 域名的 DNS 隧道：
/// - 隧道内虚拟 DNS 服务器 10.9.0.1，仅对 matchDomains（GitHub 后缀）生效；
/// - 拦截到 UDP/53 查询后，用 DoH 抢答解析（优先使用 App 端 TLS 验证过的 IP）；
/// - 其他流量完全不走隧道。
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let resolver = TunnelResolver()
    private var readLoopActive = false

    // MARK: - NEPacketTunnelProvider

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "10.9.0.1")

        let ipv4 = NEIPv4Settings(addresses: ["10.9.0.2"], subnetMasks: ["255.255.255.252"])
        // 只把去往虚拟 DNS 服务器 10.9.0.1 的流量路由进隧道
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: "10.9.0.1", subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ipv4

        // 系统 DNS 指向隧道内虚拟 DNS，且只对 GitHub 后缀域名生效（分域解析）
        let dns = NEDNSSettings(servers: ["10.9.0.1"])
        dns.matchDomains = GitHubDomains.suffixes
        settings.dnsSettings = dns
        settings.mtu = 1500

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                completionHandler(error)
                return
            }
            self?.startReadLoop()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        readLoopActive = false
        completionHandler()
    }

    // MARK: - 收包循环

    private func startReadLoop() {
        readLoopActive = true
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self, self.readLoopActive else { return }
            for packet in packets {
                self.handle(packet: packet)
            }
            if self.readLoopActive {
                // 异步续读，避免同步递归过深
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    self?.startReadLoop()
                }
            }
        }
    }

    private func handle(packet: Data) {
        let bytes = [UInt8](packet)
        guard bytes.count >= 28 else { return }
        guard bytes[0] >> 4 == 4 else { return }            // 仅 IPv4
        let ihl = Int(bytes[0] & 0x0F) * 4
        guard ihl >= 20, bytes.count >= ihl + 8 else { return }
        guard bytes[9] == 17 else { return }                // 仅 UDP

        let srcIP = Array(bytes[12..<16])
        let srcPort = UInt16(bytes[ihl]) << 8 | UInt16(bytes[ihl + 1])
        let dstPort = UInt16(bytes[ihl + 2]) << 8 | UInt16(bytes[ihl + 3])
        guard dstPort == 53 else { return }

        let udpLen = Int(UInt16(bytes[ihl + 4]) << 8 | UInt16(bytes[ihl + 5]))
        let payloadEnd = min(bytes.count, ihl + max(udpLen, 8))
        guard payloadEnd > ihl + 8 else { return }
        let payload = Data(bytes[(ihl + 8)..<payloadEnd])
        guard let query = DNSPacket.parse(payload) else { return }

        Task { [weak self] in
            guard let self else { return }
            let responsePayload = await self.buildAnswer(for: query)
            let udpPacket = Self.makeUDPResponse(srcIP: srcIP, srcPort: srcPort, dnsPayload: responsePayload)
            self.packetFlow.writePackets([udpPacket], withProtocols: [NSNumber(value: AF_INET)])
        }
    }

    // MARK: - DNS 应答

    private func buildAnswer(for query: ParsedDNSQuery) async -> Data {
        let name = query.name

        // 理论上 matchDomains 已限定只送 GitHub 域名进来；兜底：非 GitHub 域名走国内 DoH 正常解析
        if !GitHubDomains.isGitHubDomain(name) {
            guard query.qtype == DNSPacket.typeA || query.qtype == DNSPacket.typeAAAA else {
                return DNSPacket.buildEmptyResponse(for: query)
            }
            let type = query.qtype == DNSPacket.typeA ? "A" : "AAAA"
            let addrs = await resolver.resolvePassthrough(name: name, recordType: type)
            if addrs.isEmpty { return DNSPacket.buildEmptyResponse(for: query) }
            return DNSPacket.buildResponse(for: query, addresses: addrs)
        }

        // 仅应答 A / AAAA；HTTPS(SVCB)、TXT 等类型返回 NODATA，客户端自动回退到 A 记录
        guard query.qtype == DNSPacket.typeA || query.qtype == DNSPacket.typeAAAA else {
            return DNSPacket.buildEmptyResponse(for: query)
        }
        let type = query.qtype == DNSPacket.typeA ? "A" : "AAAA"
        let addrs = await resolver.resolve(name: name, recordType: type)
        if addrs.isEmpty { return DNSPacket.buildEmptyResponse(for: query) }
        return DNSPacket.buildResponse(for: query, addresses: addrs)
    }

    // MARK: - IPv4 / UDP 报文封装

    private static func makeUDPResponse(srcIP: [UInt8], srcPort: UInt16, dnsPayload: Data) -> Data {
        let payload = [UInt8](dnsPayload)
        let udpLen = 8 + payload.count
        let totalLen = 20 + udpLen

        var pkt = [UInt8](repeating: 0, count: totalLen)
        pkt[0] = 0x45                                    // Version 4, IHL 5
        pkt[2] = UInt8((totalLen >> 8) & 0xFF)
        pkt[3] = UInt8(totalLen & 0xFF)
        pkt[4] = 0x4A; pkt[5] = 0x11                     // IP ID（任意）
        pkt[6] = 0x40                                    // DF
        pkt[8] = 64                                      // TTL
        pkt[9] = 17                                      // UDP
        pkt[12] = 10; pkt[13] = 9; pkt[14] = 0; pkt[15] = 1   // 源：虚拟 DNS 10.9.0.1
        pkt[16] = srcIP[0]; pkt[17] = srcIP[1]; pkt[18] = srcIP[2]; pkt[19] = srcIP[3]

        let sum = ipChecksum(pkt)
        pkt[10] = UInt8((sum >> 8) & 0xFF)
        pkt[11] = UInt8(sum & 0xFF)

        let u = 20
        pkt[u] = 0; pkt[u + 1] = 53                      // 源端口 53
        pkt[u + 2] = UInt8(srcPort >> 8); pkt[u + 3] = UInt8(srcPort & 0xFF) // 目的端口 = 原源端口
        pkt[u + 4] = UInt8((udpLen >> 8) & 0xFF); pkt[u + 5] = UInt8(udpLen & 0xFF)
        // UDP 校验和置 0（IPv4 下合法，接收端会忽略）
        for i in 0..<payload.count { pkt[u + 8 + i] = payload[i] }
        return Data(pkt)
    }

    private static func ipChecksum(_ pkt: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < 20 {
            sum += (UInt32(pkt[i]) << 8) | UInt32(pkt[i + 1])
            i += 2
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return UInt16(~sum & 0xFFFF)
    }
}

// MARK: - 隧道内解析器（actor 串行化缓存）

actor TunnelResolver {
    private struct CacheEntry {
        let addresses: [String]
        let expiresAt: Date
    }

    private let session: URLSession
    private var cache: [String: CacheEntry] = [:]
    private var cachedMap: VerifiedDNSMap?
    private var mapLoadedAt: Date?

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.timeoutIntervalForResource = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg)
    }

    /// GitHub 域名解析：App 端 TLS 验证结果优先 → 实时 DoH 抢答 → 缓存
    func resolve(name: String, recordType: String) async -> [String] {
        let lowered = name.lowercased()
        let key = lowered + "|" + recordType
        if let c = cache[key], c.expiresAt > Date() { return c.addresses }

        // 1. App 端已验证（TLS 握手成功、延迟最低）的 IP
        if let map = currentMap(), let entry = map.entry(for: lowered) {
            if recordType == "A" {
                if let best = entry.preferred, !best.isEmpty {
                    cache[key] = CacheEntry(addresses: [best], expiresAt: Date().addingTimeInterval(300))
                    return [best]
                }
                if !entry.ipv4.isEmpty {
                    cache[key] = CacheEntry(addresses: entry.ipv4, expiresAt: Date().addingTimeInterval(300))
                    return entry.ipv4
                }
            } else if !entry.ipv6.isEmpty {
                cache[key] = CacheEntry(addresses: entry.ipv6, expiresAt: Date().addingTimeInterval(300))
                return entry.ipv6
            }
        }

        // 2. 实时 DoH 抢答（加密查询，天然不受本地 DNS 污染影响）
        let providers: [DoHProvider] = recordType == "AAAA"
            ? [.alidns, .dnspod, .cloudflare, .google]
            : [.alidns, .dnspod, .cloudflare, .google, .quad9]
        if let answer = await DoHClient.raceFirst(name: lowered, type: recordType, providers: providers, session: session) {
            cache[key] = CacheEntry(addresses: answer.addresses, expiresAt: Date().addingTimeInterval(120))
            return answer.addresses
        }

        // 3. 失败也缓存一小段时间，避免每个查询都长时间卡住
        cache[key] = CacheEntry(addresses: [], expiresAt: Date().addingTimeInterval(15))
        return []
    }

    /// 非 GitHub 域名兜底解析（正常情况下不会走到）
    func resolvePassthrough(name: String, recordType: String) async -> [String] {
        let key = name.lowercased() + "|" + recordType + "|pass"
        if let c = cache[key], c.expiresAt > Date() { return c.addresses }
        let addrs = (try? await DoHClient.resolve(name: name, type: recordType, provider: .alidns, session: session)) ?? []
        cache[key] = CacheEntry(addresses: addrs, expiresAt: Date().addingTimeInterval(60))
        return addrs
    }

    private func currentMap() -> VerifiedDNSMap? {
        if let m = cachedMap, let loaded = mapLoadedAt, Date().timeIntervalSince(loaded) < 20 {
            return m
        }
        let m = SharedStore.load()
        cachedMap = m
        mapLoadedAt = Date()
        return m
    }
}