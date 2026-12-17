import Foundation
import Darwin

/// 解析后的 DNS 查询问题段
struct ParsedDNSQuery: Sendable {
    let id: UInt16
    let flags: UInt16
    let name: String
    let qtype: UInt16
    let questionData: Data
}

/// 极简 DNS 报文解析 / 构造（仅需支持隧道内的 UDP 查询应答）
enum DNSPacket {
    static let typeA: UInt16 = 1
    static let typeAAAA: UInt16 = 28

    /// 解析 DNS 查询报文（问题段）
    static func parse(_ data: Data) -> ParsedDNSQuery? {
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else { return nil }
        let id = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        let flags = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        let qd = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
        guard qd >= 1 else { return nil }

        var offset = 12
        var labels: [String] = []
        while offset < bytes.count {
            let len = Int(bytes[offset])
            offset += 1
            if len == 0 { break }
            // 问题段不允许压缩指针
            guard len & 0xC0 == 0, offset + len <= bytes.count else { return nil }
            let label = String(bytes: bytes[offset..<(offset + len)], encoding: .utf8) ?? ""
            labels.append(label)
            offset += len
        }
        guard offset + 4 <= bytes.count else { return nil }
        let qtype = UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
        let qclass = UInt16(bytes[offset + 2]) << 8 | UInt16(bytes[offset + 3])
        guard qclass == 1 else { return nil }
        offset += 4

        let name = labels.joined(separator: ".").lowercased()
        return ParsedDNSQuery(
            id: id,
            flags: flags,
            name: name,
            qtype: qtype,
            questionData: Data(bytes[12..<offset])
        )
    }

    /// 构造带 A / AAAA 应答的响应报文
    static func buildResponse(for query: ParsedDNSQuery, addresses: [String]) -> Data {
        var answerData = Data()
        var count: UInt16 = 0
        for ip in addresses {
            guard let rdata = rdlengthAndData(ip: ip, qtype: query.qtype) else { continue }
            // 名称指针 0xC00C 指向问题段中的域名
            answerData.append(contentsOf: [0xC0, 0x0C])
            answerData.append(UInt8(query.qtype >> 8))
            answerData.append(UInt8(query.qtype & 0xFF))
            answerData.append(contentsOf: [0x00, 0x01]) // CLASS IN
            answerData.append(contentsOf: [0x00, 0x00, 0x00, 0x3C]) // TTL 60s
            answerData.append(rdata)
            count += 1
            if count >= 8 { break }
        }
        return assemble(query: query, answerData: answerData, answerCount: count, rcode: 0)
    }

    /// 构造空应答（NODATA / NXDOMAIN 等），避免客户端死等超时
    static func buildEmptyResponse(for query: ParsedDNSQuery, rcode: UInt8 = 0) -> Data {
        assemble(query: query, answerData: Data(), answerCount: 0, rcode: rcode)
    }

    private static func assemble(query: ParsedDNSQuery, answerData: Data, answerCount: UInt16, rcode: UInt8) -> Data {
        var msg = Data()
        msg.append(UInt8(query.id >> 8))
        msg.append(UInt8(query.id & 0xFF))
        let rd = query.flags & 0x0100
        let flags: UInt16 = 0x8000 | 0x0080 | rd | UInt16(rcode & 0x0F) // QR=1, RA=1, 保留 RD
        msg.append(UInt8(flags >> 8))
        msg.append(UInt8(flags & 0xFF))
        msg.append(contentsOf: [0x00, 0x01]) // QDCOUNT = 1
        msg.append(UInt8(answerCount >> 8))
        msg.append(UInt8(answerCount & 0xFF))
        msg.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // NSCOUNT / ARCOUNT
        msg.append(query.questionData)
        msg.append(answerData)
        return msg
    }

    private static func rdlengthAndData(ip: String, qtype: UInt16) -> Data? {
        if qtype == typeA {
            var addr = in_addr()
            guard inet_pton(AF_INET, ip, &addr) == 1 else { return nil }
            let raw = withUnsafeBytes(of: &addr) { Data($0) }
            return Data([0x00, 0x04]) + raw
        }
        if qtype == typeAAAA {
            var addr = in6_addr()
            guard inet_pton(AF_INET6, ip, &addr) == 1 else { return nil }
            let raw = withUnsafeBytes(of: &addr) { Data($0) }
            return Data([0x00, 0x10]) + raw
        }
        return nil
    }
}