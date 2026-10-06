import Foundation

// Wire protocol — mirrors shared/protocol.ts. JSON over WebSocket,
// coordinates normalized to [0, 1] relative to the active drawing rect.

enum PenTool: String, Codable, CaseIterable {
    case pen, highlighter, eraser, laser
}

enum WireMessage {
    case hello(role: String)
    case strokeBegin(id: String, tool: PenTool, color: String, size: Double)
    case strokePoint(id: String, x: Double, y: Double, pressure: Double, t: Double)
    case strokeEnd(id: String)
    case clear
    case undo
    case overlayRect(width: Double, height: Double)
    // Pencil hover position (iPad → Mac). active=false when the pencil leaves
    // hover range. Older receivers skip unknown message types safely.
    case hover(x: Double, y: Double, active: Bool)
    // iPad → Mac remote control: lock/unlock the overlay (edit vs draw mode).
    case setEdit(edit: Bool)
    // iPad → Mac: overlay background ("transparent" | "white" | "black").
    case board(mode: String)
    // Mac → iPad: current overlay state, pushed on connect and on change.
    case state(edit: Bool, board: String)
    // iPad → Mac: call/media quick action.
    // "mic" | "cam" | "hand" (app-aware shortcuts) | "mic_system" | "out_mute".
    case mediaAction(action: String)
    // iPad → Mac: absolute output volume (0..1).
    case setVolume(volume: Double)
    // Mac → iPad: media/call state, pushed on connect and on change.
    // app = detected call app label ("Zoom" | "Teams" | "Meet") or nil,
    // ax = Mac has the Accessibility permission app shortcuts need,
    // cam = something is capturing the camera (only sent while app != nil),
    // appMic = the call app's own mic state via AX (true = muted; nil unknown).
    case mediaState(volume: Double, outMuted: Bool, micMuted: Bool, app: String?, ax: Bool,
                    cam: Bool?, appMic: Bool?)
}

extension WireMessage: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, role, id, tool, color, size, x, y, pressure, t, width, height, active,
             edit, board, action, volume, outMuted, micMuted, app, ax, cam, appMic
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "hello":
            self = .hello(role: try c.decodeIfPresent(String.self, forKey: .role) ?? "mac")
        case "stroke_begin":
            self = .strokeBegin(
                id: try c.decode(String.self, forKey: .id),
                tool: try c.decode(PenTool.self, forKey: .tool),
                color: try c.decode(String.self, forKey: .color),
                size: try c.decode(Double.self, forKey: .size))
        case "stroke_point":
            self = .strokePoint(
                id: try c.decode(String.self, forKey: .id),
                x: try c.decode(Double.self, forKey: .x),
                y: try c.decode(Double.self, forKey: .y),
                pressure: try c.decode(Double.self, forKey: .pressure),
                t: try c.decode(Double.self, forKey: .t))
        case "stroke_end":
            self = .strokeEnd(id: try c.decode(String.self, forKey: .id))
        case "clear":
            self = .clear
        case "undo":
            self = .undo
        case "overlay_rect":
            self = .overlayRect(
                width: try c.decode(Double.self, forKey: .width),
                height: try c.decode(Double.self, forKey: .height))
        case "hover":
            self = .hover(
                x: try c.decode(Double.self, forKey: .x),
                y: try c.decode(Double.self, forKey: .y),
                active: try c.decodeIfPresent(Bool.self, forKey: .active) ?? false)
        case "set_edit":
            self = .setEdit(edit: try c.decode(Bool.self, forKey: .edit))
        case "board":
            self = .board(mode: try c.decode(String.self, forKey: .board))
        case "state":
            self = .state(
                edit: try c.decode(Bool.self, forKey: .edit),
                board: try c.decodeIfPresent(String.self, forKey: .board) ?? "transparent")
        case "media_action":
            self = .mediaAction(action: try c.decode(String.self, forKey: .action))
        case "set_volume":
            self = .setVolume(volume: try c.decode(Double.self, forKey: .volume))
        case "media_state":
            self = .mediaState(
                volume: try c.decode(Double.self, forKey: .volume),
                outMuted: try c.decodeIfPresent(Bool.self, forKey: .outMuted) ?? false,
                micMuted: try c.decodeIfPresent(Bool.self, forKey: .micMuted) ?? false,
                app: try c.decodeIfPresent(String.self, forKey: .app),
                ax: try c.decodeIfPresent(Bool.self, forKey: .ax) ?? false,
                cam: try c.decodeIfPresent(Bool.self, forKey: .cam),
                appMic: try c.decodeIfPresent(Bool.self, forKey: .appMic))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c, debugDescription: "unknown message type \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hello(let role):
            try c.encode("hello", forKey: .type)
            try c.encode(role, forKey: .role)
        case .strokeBegin(let id, let tool, let color, let size):
            try c.encode("stroke_begin", forKey: .type)
            try c.encode(id, forKey: .id)
            try c.encode(tool, forKey: .tool)
            try c.encode(color, forKey: .color)
            try c.encode(size, forKey: .size)
        case .strokePoint(let id, let x, let y, let pressure, let t):
            try c.encode("stroke_point", forKey: .type)
            try c.encode(id, forKey: .id)
            try c.encode((x * 10_000).rounded() / 10_000, forKey: .x)
            try c.encode((y * 10_000).rounded() / 10_000, forKey: .y)
            try c.encode((pressure * 1_000).rounded() / 1_000, forKey: .pressure)
            try c.encode((t * 10).rounded() / 10, forKey: .t)
        case .strokeEnd(let id):
            try c.encode("stroke_end", forKey: .type)
            try c.encode(id, forKey: .id)
        case .clear:
            try c.encode("clear", forKey: .type)
        case .undo:
            try c.encode("undo", forKey: .type)
        case .overlayRect(let width, let height):
            try c.encode("overlay_rect", forKey: .type)
            try c.encode(width, forKey: .width)
            try c.encode(height, forKey: .height)
        case .hover(let x, let y, let active):
            try c.encode("hover", forKey: .type)
            try c.encode((x * 10_000).rounded() / 10_000, forKey: .x)
            try c.encode((y * 10_000).rounded() / 10_000, forKey: .y)
            try c.encode(active, forKey: .active)
        case .setEdit(let edit):
            try c.encode("set_edit", forKey: .type)
            try c.encode(edit, forKey: .edit)
        case .board(let mode):
            try c.encode("board", forKey: .type)
            try c.encode(mode, forKey: .board)
        case .state(let edit, let board):
            try c.encode("state", forKey: .type)
            try c.encode(edit, forKey: .edit)
            try c.encode(board, forKey: .board)
        case .mediaAction(let action):
            try c.encode("media_action", forKey: .type)
            try c.encode(action, forKey: .action)
        case .setVolume(let volume):
            try c.encode("set_volume", forKey: .type)
            try c.encode((volume * 1_000).rounded() / 1_000, forKey: .volume)
        case .mediaState(let volume, let outMuted, let micMuted, let app, let ax, let cam,
                         let appMic):
            try c.encode("media_state", forKey: .type)
            try c.encode((volume * 1_000).rounded() / 1_000, forKey: .volume)
            try c.encode(outMuted, forKey: .outMuted)
            try c.encode(micMuted, forKey: .micMuted)
            try c.encodeIfPresent(app, forKey: .app)
            try c.encode(ax, forKey: .ax)
            try c.encodeIfPresent(cam, forKey: .cam)
            try c.encodeIfPresent(appMic, forKey: .appMic)
        }
    }
}
