import Darwin
import Foundation
import Network

// Two listeners, one wire protocol:
// - WebSocket on port 8787 (QR / manual pairing over the LAN, legacy clients)
// - Raw length-prefixed TCP on an ephemeral port, advertised over Bonjour
//   with peer-to-peer enabled — reachable via infrastructure WiFi *or* AWDL
//   (direct device-to-device WiFi, no router needed).
// Listening + advertising don't trigger the macOS local-network prompt (TN3179).
final class OverlayServer {
    enum Kind { case webSocket, raw }

    final class Client {
        let conn: NWConnection
        let kind: Kind
        let frames = FrameBuffer()

        init(conn: NWConnection, kind: Kind) {
            self.conn = conn
            self.kind = kind
        }
    }

    var onMessage: ((WireMessage) -> Void)?
    var onClientCountChanged: ((Int) -> Void)?
    // Called for each new client so current state (overlay_rect) can be pushed.
    var onClientConnected: ((Client) -> Void)?

    private(set) var port: UInt16
    let serviceName: String
    private var wsListener: NWListener?
    private var p2pListener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private let queue = DispatchQueue(label: "overlay.server")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(port: UInt16 = 8787) {
        self.port = port
        self.serviceName = Host.current().localizedName ?? "Mac"
    }

    func start() throws {
        try startWebSocketListener()
        startP2PListener()
    }

    func stop() {
        wsListener?.cancel()
        p2pListener?.cancel()
        for (_, client) in clients { client.conn.cancel() }
        clients.removeAll()
    }

    var lanURL: String {
        "ws://\(Self.lanIP() ?? "127.0.0.1"):\(port)"
    }

    // MARK: - Listeners

    private func startWebSocketListener() throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)

        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] conn in
            self?.accept(conn, kind: .webSocket)
        }
        listener.start(queue: queue)
        wsListener = listener
        print("[server] ws listening on \(lanURL)")
    }

    private func startP2PListener() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        do {
            let listener = try NWListener(using: params)
            listener.service = NWListener.Service(name: serviceName,
                                                  type: "_ipadoverlay._tcp")
            listener.newConnectionHandler = { [weak self] conn in
                self?.accept(conn, kind: .raw)
            }
            listener.start(queue: queue)
            p2pListener = listener
            print("[server] advertising \"\(serviceName)\" (_ipadoverlay._tcp, peer-to-peer)")
        } catch {
            // Non-fatal: QR/manual pairing over the WS listener still works.
            print("[server] p2p listener failed: \(error)")
        }
    }

    // MARK: - Clients

    private func accept(_ conn: NWConnection, kind: Kind) {
        let client = Client(conn: conn, kind: kind)
        let key = ObjectIdentifier(conn)
        clients[key] = client
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                print("[server] \(kind) client connected (\(self.clients.count))")
                self.onClientCountChanged?(self.clients.count)
                self.onClientConnected?(client)
            case .failed, .cancelled:
                self.clients.removeValue(forKey: key)
                print("[server] client left (\(self.clients.count))")
                self.onClientCountChanged?(self.clients.count)
            default:
                break
            }
        }
        conn.start(queue: queue)
        switch kind {
        case .webSocket: receiveWS(client)
        case .raw: receiveRaw(client)
        }
    }

    private func receiveWS(_ client: Client) {
        client.conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty,
               let msg = try? self.decoder.decode(WireMessage.self, from: data) {
                self.onMessage?(msg)
            }
            if error == nil {
                self.receiveWS(client)
            } else {
                client.conn.cancel()
            }
        }
    }

    private func receiveRaw(_ client: Client) {
        client.conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data {
                for frame in client.frames.append(data) {
                    if let msg = try? self.decoder.decode(WireMessage.self, from: frame) {
                        self.onMessage?(msg)
                    }
                }
            }
            if error == nil, !complete {
                self.receiveRaw(client)
            } else {
                client.conn.cancel()
            }
        }
    }

    // MARK: - Sending

    func broadcast(_ msg: WireMessage) {
        queue.async { [weak self] in
            guard let self, !self.clients.isEmpty,
                  let data = try? self.encoder.encode(msg) else { return }
            for (_, client) in self.clients { self.sendData(data, to: client) }
        }
    }

    func send(_ msg: WireMessage, to client: Client) {
        queue.async { [weak self] in
            guard let self, let data = try? self.encoder.encode(msg) else { return }
            self.sendData(data, to: client)
        }
    }

    private func sendData(_ data: Data, to client: Client) {
        switch client.kind {
        case .webSocket:
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
            client.conn.send(content: data, contentContext: context, isComplete: true,
                             completion: .contentProcessed { _ in })
        case .raw:
            client.conn.send(content: Framing.encode(data),
                             completion: .contentProcessed { _ in })
        }
    }

    // First non-loopback IPv4, preferring en* (WiFi/Ethernet) interfaces.
    static func lanIP() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr = ifaddr
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let ifa = p.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0,
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len),
                              &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let addr = String(cString: host)
            if String(cString: ifa.ifa_name).hasPrefix("en") { return addr }
            if fallback == nil { fallback = addr }
        }
        return fallback
    }
}
