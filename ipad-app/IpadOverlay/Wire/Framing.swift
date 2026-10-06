import Foundation

// Length-prefixed framing for the raw TCP (peer-to-peer/AWDL) transport:
// 4-byte big-endian payload length + JSON payload. The WebSocket transport
// doesn't need this — WS frames are message-oriented already.
enum Framing {
    static let maxFrame = 4 * 1024 * 1024

    static func encode(_ payload: Data) -> Data {
        var length = UInt32(payload.count).bigEndian
        var data = Data(bytes: &length, count: 4)
        data.append(payload)
        return data
    }
}

// Stateful reassembly buffer for the receive side.
final class FrameBuffer {
    private var buffer = Data()

    func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    // Appends raw bytes and returns any complete frames.
    func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let length = buffer[start ..< start + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard length <= Framing.maxFrame else {
                // Corrupt stream — drop everything; the connection will resync.
                reset()
                return frames
            }
            guard buffer.count >= 4 + Int(length) else { break }
            let payloadStart = start + 4
            frames.append(Data(buffer[payloadStart ..< payloadStart + Int(length)]))
            buffer.removeFirst(4 + Int(length))
        }
        return frames
    }
}
