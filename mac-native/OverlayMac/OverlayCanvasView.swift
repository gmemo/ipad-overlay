import AppKit

// Renders incoming iPad strokes; also draws the edit-mode chrome (border +
// hint) so the whole overlay is a single view.
final class OverlayCanvasView: NSView {
    var editMode = true {
        didSet { needsDisplay = true }
    }

    private var strokes: [String: MacStroke] = [:]
    private var order: [String] = []

    private struct LaserPoint {
        var pos: CGPoint // normalized
        var born: CFTimeInterval
        var color: NSColor
        var size: CGFloat
    }
    private var lasers: [LaserPoint] = []
    private var link: CADisplayLink?
    private static let laserLifetime: CFTimeInterval = 0.5

    // Pencil hover cursor (normalized position from the iPad).
    private var hoverPos: CGPoint?
    private var hoverTimeout: Timer?

    override var isFlipped: Bool { true } // top-left origin, matching the wire protocol

    var boardMode: BoardMode = .transparent {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Redraw every frame while the window is live-resized — with
        // .onSetNeedsDisplay the layer stretches stale pixels and the old
        // border ghosts across the transparent window.
        layerContentsRedrawPolicy = .duringViewResize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    // MARK: - Incoming messages (main thread)

    func handle(_ msg: WireMessage) {
        switch msg {
        case .strokeBegin(let id, let tool, let color, let size):
            let s = MacStroke(id: id, tool: tool, colorHex: color, size: size)
            strokes[id] = s
            if tool != .laser { order.append(id) }
        case .strokePoint(let id, let x, let y, let pressure, _):
            guard let s = strokes[id] else { return }
            if s.tool == .laser {
                lasers.append(LaserPoint(pos: CGPoint(x: x, y: y),
                                         born: CACurrentMediaTime(),
                                         color: s.color,
                                         size: CGFloat(s.size)))
                ensureLink()
            } else {
                s.normPoints.append(InkPoint(pos: CGPoint(x: x, y: y),
                                             pressure: pressure))
            }
        case .strokeEnd(let id):
            guard let s = strokes[id] else { return }
            if s.tool == .laser {
                strokes.removeValue(forKey: id)
            } else {
                s.done = true
            }
        case .undo:
            if let id = order.popLast() { strokes.removeValue(forKey: id) }
        case .clear:
            strokes.removeAll()
            order.removeAll()
            lasers.removeAll()
        case .hover(let x, let y, let active):
            hoverPos = active ? CGPoint(x: x, y: y) : nil
            hoverTimeout?.invalidate()
            hoverTimeout = nil
            if active {
                // Safety: clear the cursor if hover updates stop arriving
                // (connection drop mid-hover).
                hoverTimeout = Timer.scheduledTimer(withTimeInterval: 1.5,
                                                    repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        self?.hoverPos = nil
                        self?.needsDisplay = true
                    }
                }
            }
        default:
            return
        }
        needsDisplay = true
    }

    // MARK: - Laser fade

    private func ensureLink() {
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        lasers.removeAll { now - $0.born > Self.laserLifetime }
        if lasers.isEmpty {
            link?.invalidate()
            link = nil
        }
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size

        // Whiteboard/blackboard fill. Strokes render inside a transparency
        // layer so the eraser's .clear blend only clears ink, not the board.
        let hasBoard = boardMode != .transparent
        if hasBoard {
            ctx.setFillColor(boardMode == .white
                             ? NSColor.white.cgColor
                             : NSColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1).cgColor)
            ctx.fill(bounds)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        for id in order {
            guard let s = strokes[id], !s.normPoints.isEmpty else { continue }
            ctx.saveGState()
            if s.tool == .eraser {
                ctx.setBlendMode(.clear)
                ctx.setFillColor(NSColor.black.cgColor)
            } else {
                ctx.setFillColor(s.color.cgColor)
                ctx.setAlpha(s.tool == .highlighter ? 0.35 : 1)
            }
            ctx.addPath(s.path(in: size))
            ctx.fillPath()
            ctx.restoreGState()
        }

        if !lasers.isEmpty {
            let now = CACurrentMediaTime()
            for p in lasers {
                let opacity = max(0, 1 - (now - p.born) / Self.laserLifetime)
                let x = p.pos.x * size.width
                let y = p.pos.y * size.height
                let core = max(4, p.size * 1.5)
                let glow = core * 3
                ctx.setFillColor(p.color.cgColor)
                ctx.setAlpha(opacity * 0.25)
                ctx.fillEllipse(in: CGRect(x: x - glow, y: y - glow,
                                           width: glow * 2, height: glow * 2))
                ctx.setAlpha(opacity)
                ctx.fillEllipse(in: CGRect(x: x - core, y: y - core,
                                           width: core * 2, height: core * 2))
            }
            ctx.setAlpha(1)
        }

        if hasBoard {
            ctx.endTransparencyLayer()
        }

        if let hover = hoverPos {
            let x = hover.x * size.width
            let y = hover.y * size.height
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 3,
                          color: NSColor.black.withAlphaComponent(0.6).cgColor)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: x - 8, y: y - 8, width: 16, height: 16))
            ctx.setFillColor(NSColor(hex: "#0a84ff")!.cgColor)
            ctx.fillEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
            ctx.restoreGState()
        }

        if editMode {
            drawEditChrome(ctx)
        }
    }

    private func drawEditChrome(_ ctx: CGContext) {
        let accent = NSColor(hex: "#0a84ff")!.cgColor
        ctx.saveGState()
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.04).cgColor)
        ctx.fill(bounds)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [7, 5])
        ctx.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
        ctx.restoreGState()

        // Accent corner brackets — makes the resizable region obvious.
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        let inset: CGFloat = 4
        let len: CGFloat = 22
        let r = bounds.insetBy(dx: inset, dy: inset)
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: r.minX, y: r.minY + len), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + len, y: r.minY)),
            (CGPoint(x: r.maxX - len, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + len)),
            (CGPoint(x: r.maxX, y: r.maxY - len), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX - len, y: r.maxY)),
            (CGPoint(x: r.minX + len, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - len))
        ]
        for (a, corner, b) in corners {
            ctx.move(to: a)
            ctx.addLine(to: corner)
            ctx.addLine(to: b)
        }
        ctx.strokePath()
        ctx.restoreGState()

        let hint = "Edit mode — drag/resize this rect · ⌘⇧E to lock & draw"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75)
        ]
        let str = NSAttributedString(string: hint, attributes: attrs)
        let sz = str.size()
        let pad: CGFloat = 8
        let box = NSRect(x: bounds.midX - sz.width / 2 - pad,
                         y: 14,
                         width: sz.width + pad * 2,
                         height: sz.height + 10)
        let path = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(0.55).setFill()
        path.fill()
        str.draw(at: NSPoint(x: box.minX + pad, y: box.minY + 5))
    }
}
