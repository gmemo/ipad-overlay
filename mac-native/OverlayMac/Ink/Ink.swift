import AppKit

struct InkPoint {
    var pos: CGPoint
    var pressure: CGFloat
}

// A stroke received from the iPad. Points stay normalized (0..1); the outline
// is built at draw time for the current canvas size and cached once done.
final class MacStroke {
    let id: String
    let tool: PenTool
    let color: NSColor
    let size: Double
    var normPoints: [InkPoint] = []
    var done = false

    private var cachedPath: CGPath?
    private var cachedSize: CGSize = .zero

    init(id: String, tool: PenTool, colorHex: String, size: Double) {
        self.id = id
        self.tool = tool
        self.color = NSColor(hex: colorHex) ?? .systemBlue
        self.size = size
    }

    func path(in canvasSize: CGSize) -> CGPath {
        if done, let cachedPath, cachedSize == canvasSize { return cachedPath }
        let scaled = normPoints.map {
            InkPoint(pos: CGPoint(x: $0.pos.x * canvasSize.width,
                                  y: $0.pos.y * canvasSize.height),
                     pressure: $0.pressure)
        }
        let multiplier: CGFloat = tool == .highlighter ? 3 : tool == .eraser ? 6 : 1
        let path = StrokeOutline.outline(points: scaled,
                                         size: CGFloat(size) * multiplier,
                                         thinning: tool == .pen)
        if done {
            cachedPath = path
            cachedSize = canvasSize
        }
        return path
    }
}

// Same variable-width outline algorithm as the iPad app (kept in sync until
// both move into a shared Swift package).
enum StrokeOutline {
    static func outline(points raw: [InkPoint], size: CGFloat, thinning: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = raw.first else { return path }

        func radius(_ pressure: CGFloat) -> CGFloat {
            let r = max(0.5, size / 2)
            return thinning ? r * (0.35 + 0.65 * pressure) : r
        }

        var pts: [InkPoint] = [first]
        var ema = first.pos
        var emaP = first.pressure
        for p in raw.dropFirst() {
            ema = CGPoint(x: ema.x + (p.pos.x - ema.x) * 0.55,
                          y: ema.y + (p.pos.y - ema.y) * 0.55)
            emaP += (p.pressure - emaP) * 0.5
            if let last = pts.last, hypot(ema.x - last.pos.x, ema.y - last.pos.y) < 0.75 {
                continue
            }
            pts.append(InkPoint(pos: ema, pressure: emaP))
        }

        if pts.count == 1 {
            let r = max(radius(pts[0].pressure), size * 0.3)
            path.addEllipse(in: CGRect(x: pts[0].pos.x - r, y: pts[0].pos.y - r,
                                       width: r * 2, height: r * 2))
            return path
        }

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        var dirs: [CGPoint] = []
        left.reserveCapacity(pts.count)
        right.reserveCapacity(pts.count)
        dirs.reserveCapacity(pts.count)
        for i in pts.indices {
            let a = pts[max(0, i - 1)].pos
            let b = pts[min(pts.count - 1, i + 1)].pos
            var dx = b.x - a.x
            var dy = b.y - a.y
            let len = max(0.0001, hypot(dx, dy))
            dx /= len
            dy /= len
            dirs.append(CGPoint(x: dx, y: dy))
            let r = radius(pts[i].pressure)
            left.append(CGPoint(x: pts[i].pos.x - dy * r, y: pts[i].pos.y + dx * r))
            right.append(CGPoint(x: pts[i].pos.x + dy * r, y: pts[i].pos.y - dx * r))
        }

        let n = pts.count - 1
        let rStart = radius(pts[0].pressure)
        let rEnd = radius(pts[n].pressure)

        path.move(to: left[0])
        for i in 1...n { path.addLine(to: left[i]) }
        path.addQuadCurve(to: right[n],
                          control: CGPoint(x: pts[n].pos.x + dirs[n].x * rEnd * 2,
                                           y: pts[n].pos.y + dirs[n].y * rEnd * 2))
        for i in stride(from: n - 1, through: 0, by: -1) { path.addLine(to: right[i]) }
        path.addQuadCurve(to: left[0],
                          control: CGPoint(x: pts[0].pos.x - dirs[0].x * rStart * 2,
                                           y: pts[0].pos.y - dirs[0].y * rStart * 2))
        path.closeSubpath()
        return path
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                  green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255,
                  alpha: 1)
    }
}
