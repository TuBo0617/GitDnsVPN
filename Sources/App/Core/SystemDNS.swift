import Foundation
import Darwin

/// 读取系统当前 DNS 解析结果（用于判断"系统 DNS 是否已被污染"）
enum SystemDNS {
    static func resolveIPv4(_ host: String) async -> [String] {
        await Task.detached(priority: .utility) { () -> [String] in
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var res: UnsafeMutablePointer<addrinfo>?
            let rc = getaddrinfo(host, nil, &hints, &res)
            guard rc == 0, let head = res else { return [] }
            defer { freeaddrinfo(head) }

            var out: [String] = []
            var cur: UnsafeMutablePointer<addrinfo>? = head
            while let p = cur {
                if let sa = p.pointee.ai_addr {
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, UnsafeRawPointer(sa), &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let s = String(cString: buf)
                        if !out.contains(s) { out.append(s) }
                    }
                }
                cur = p.pointee.ai_next
            }
            return out
        }.value
    }
}