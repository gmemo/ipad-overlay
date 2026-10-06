import UIKit

// Transparent capture/render layer for the laser tool. PencilKit knows nothing
// about lasers: when the custom picker item is selected this view un-hides,
// intercepts all touches (so PKCanvasView never draws), streams laser points
// over the wire, and renders the local fading trail.
final class LaserView: UIView {
    var pencilOnly = true
    var onBegin: (() -> Void)?
    var onPoint: ((CGPoint, TimeInterval) -> Void)? // normalized position, ms since begin
    var onEnd: (() -> Void)?

    private var activeTouch: UITouch?
    private var startTime: TimeInterval = 0

    private struct TrailPoint {
        var pos: CGPoint
        var born: CFTimeInterval
    }
    private var trail: [TrailPoint] = []
    private var link: CADisplayLink?
    private static let lifetime: CFTimeInterval = 0.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil else { return }
        let touch: UITouch?
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            touch = pencil
        } else {
            touch = pencilOnly ? nil : touches.first
        }
        guard let touch else { return }
        activeTouch = touch
        startTime = touch.timestamp
        onBegin?()
        push(touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        for t in event?.coalescedTouches(for: active) ?? [active] {
            push(t)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches)
    }

    private func finish(_ touches: Set<UITouch>) {
        guard let active = activeTouch, touches.contains(active) else { return }
        activeTouch = nil
        onEnd?()
    }

    private func push(_ touch: UITouch) {
        let loc = touch.preciseLocation(in: self)
        trail.append(TrailPoint(pos: loc, born: CACurrentMediaTime()))
        ensureLink()
        setNeedsDisplay()
        let nx = min(1, max(0, loc.x / max(1, bounds.width)))
        let ny = min(1, max(0, loc.y / max(1, bounds.height)))
        onPoint?(CGPoint(x: nx, y: ny), (touch.timestamp - startTime) * 1000)
    }

    private func ensureLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        trail.removeAll { now - $0.born > Self.lifetime }
        if trail.isEmpty, activeTouch == nil {
            link?.invalidate()
            link = nil
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !trail.isEmpty else { return }
        let now = CACurrentMediaTime()
        let color = UIColor(hex: "#ff3b30") ?? .systemRed
        ctx.setFillColor(color.cgColor)
        for p in trail {
            let opacity = max(0, 1 - (now - p.born) / Self.lifetime)
            let core: CGFloat = 9
            let glow = core * 3
            ctx.setAlpha(opacity * 0.25)
            ctx.fillEllipse(in: CGRect(x: p.pos.x - glow, y: p.pos.y - glow,
                                       width: glow * 2, height: glow * 2))
            ctx.setAlpha(opacity)
            ctx.fillEllipse(in: CGRect(x: p.pos.x - core, y: p.pos.y - core,
                                       width: core * 2, height: core * 2))
        }
        ctx.setAlpha(1)
    }
}
