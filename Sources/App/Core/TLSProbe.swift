import Foundation
import Network
import Security

struct ProbeResult: Sendable {
    let ip: String
    let port: UInt16
    let ok: Bool
    let latencyMs: Double?
    let error: String?
}

/// 通过「直连候选 IP + SNI = 域名 + 强制证书校验」做 TLS 握手探测。
/// - 能握手成功 → 该 IP 确实能以该域名身份提供 HTTPS（可信、未被污染）；
/// - 握手失败 / 超时 → 该 IP 是污染结果或不可达。
/// 同时记录握手耗时作为"速度"指标。
enum TLSProbe {
    static func probe(ip: String, port: UInt16 = 443, sni: String, timeout: TimeInterval = 4) async -> ProbeResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<ProbeResult, Never>) in
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                continuation.resume(returning: ProbeResult(ip: ip, port: port, ok: false, latencyMs: nil, error: "bad port"))
                return
            }

            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, sni)
            sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
            let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            let conn = NWConnection(host: NWEndpoint.Host(ip), port: nwPort, using: params)

            let start = DispatchTime.now()
            let queue = DispatchQueue(label: "tlsprobe.\(ip).\(sni)")
            let lock = NSLock()
            var finished = false

            func elapsedMs() -> Double {
                let now = DispatchTime.now()
                let delta = now.uptimeNanoseconds >= start.uptimeNanoseconds
                    ? now.uptimeNanoseconds - start.uptimeNanoseconds
                    : 0
                return Double(delta) / 1_000_000.0
            }

            func finish(_ result: ProbeResult) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                conn.cancel()
                continuation.resume(returning: result)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(ProbeResult(ip: ip, port: port, ok: true, latencyMs: elapsedMs(), error: nil))
                case .failed(let err):
                    finish(ProbeResult(ip: ip, port: port, ok: false, latencyMs: elapsedMs(), error: "\(err)"))
                case .waiting(let err):
                    finish(ProbeResult(ip: ip, port: port, ok: false, latencyMs: elapsedMs(), error: "\(err)"))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(ProbeResult(ip: ip, port: port, ok: false, latencyMs: nil, error: "timeout"))
            }
        }
    }
}