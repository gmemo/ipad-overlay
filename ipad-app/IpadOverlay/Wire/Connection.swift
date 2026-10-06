import Foundation
import Network

// Client connection with two transports over the same wire protocol:
// - WebSocket to a ws:// URL (QR / manual pairing, LAN)
// - Raw length-prefixed TCP to a Bonjour service endpoint, with peer-to-peer
//   enabled — Network.framework picks infrastructure WiFi or AWDL as needed.
final class Connection {
    enum Status: String {
        case disconnected, connecting, connected
    }

    enum Target {
        case wsURL(URL)
        case service(name: String, endpoint: NWEndpoint)
    }

    // Second argument: transport hint ("P2P" / "Wi-Fi") when connected.
    var onStatus: ((Status, String?) -> Void)?
    var onMessage: ((WireMessage) -> Void)?

    private var conn: NWConnection?
    private var target: Target?
    private var shouldReconnect = false
    private var ready = false
    private var generation = 0
    private let queue = DispatchQueue(label: "overlay.net")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let frames = FrameBuffer()

    private var usesWebSocket: Bool {
        if case .wsURL = target { return true }
        return false
    }

    func connect(to url: URL) {
        connect(target: .wsURL(url))
    }

    func connect(toService name: String, endpoint: NWEndpoint) {
        connect(target: .service(name: name, endpoint: endpoint))
    }

    private func connect(target: Target) {
        self.target = target
        shouldReconnect = true
        generation += 1
        open(generation: generation)
    }

    func disconnect() {
        shouldReconnect = false
        generation += 1
        ready = false
        conn?.stateUpdateHandler = nil
        conn?.cancel()
        conn = nil
        onStatus?(.disconnected, nil)
    }

    func send(_ msg: WireMessage) {
        guard ready, let conn, let data = try? encoder.encode(msg) else { return }
        if usesWebSocket {
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
            conn.send(content: data, contentContext: context, isComplete: true,
                      completion: .contentProcessed { _ in })
        } else {
            conn.send(content: Framing.encode(data),
                      completion: .contentProcessed { _ in })
        }
    }

    private func open(generation gen: Int) {
        guard let target else { return }
        conn?.stateUpdateHandler = nil
        conn?.cancel()
        ready = false
        frames.reset()

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let params = NWParameters(tls: nil, tcp: tcp)

        let c: NWConnection
        switch target {
        case .wsURL(let url):
            let ws = NWProtocolWebSocket.Options()
            ws.autoReplyPing = true
            params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
            c = NWConnection(to: .url(url), using: params)
        case .service(_, let endpoint):
            params.includePeerToPeer = true
            c = NWConnection(to: endpoint, using: params)
        }
        conn = c
        onStatus?(.connecting, nil)

        c.stateUpdateHandler = { [weak self] state in
            guard let self, gen == self.generation else { return }
            switch state {
            case .ready:
                self.ready = true
                let p2p = c.currentPath?.availableInterfaces
                    .contains { $0.name.hasPrefix("awdl") } ?? false
                self.onStatus?(.connected, p2p ? "P2P" : "Wi-Fi")
                self.send(.hello(role: "ipad"))
                if self.usesWebSocket {
                    self.receiveWS(on: c, generation: gen)
                } else {
                    self.receiveRaw(on: c, generation: gen)
                }
            case .waiting:
                self.ready = false
                self.onStatus?(.connecting, nil)
            case .failed, .cancelled:
                self.ready = false
                self.onStatus?(.disconnected, nil)
                self.scheduleReconnect(generation: gen)
            default:
                break
            }
        }
        c.start(queue: queue)
    }

    private func receiveWS(on c: NWConnection, generation gen: Int) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self, gen == self.generation else { return }
            if let data, let msg = try? self.decoder.decode(WireMessage.self, from: data) {
                self.onMessage?(msg)
            }
            if error == nil {
                self.receiveWS(on: c, generation: gen)
            }
        }
    }

    private func receiveRaw(on c: NWConnection, generation gen: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            guard let self, gen == self.generation else { return }
            if let data {
                for frame in self.frames.append(data) {
                    if let msg = try? self.decoder.decode(WireMessage.self, from: frame) {
                        self.onMessage?(msg)
                    }
                }
            }
            if error == nil, !complete {
                self.receiveRaw(on: c, generation: gen)
            } else {
                c.cancel()
            }
        }
    }

    private func scheduleReconnect(generation gen: Int) {
        guard shouldReconnect else { return }
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, gen == self.generation, self.shouldReconnect else { return }
            self.open(generation: gen)
        }
    }
}
