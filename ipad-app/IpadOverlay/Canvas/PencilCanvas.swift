import PencilKit
import SwiftUI
import UIKit

// Native drawing surface: PKCanvasView (Metal wet ink, predicted touches,
// system Pencil interactions) + PKToolPicker (the system tool palette, with a
// custom "Laser" item). A non-recognizing "spy" gesture recognizer taps the
// raw touch stream — coalesced points, real pressure — and mirrors every
// stroke over the existing wire protocol, so both Mac apps work unchanged.
struct PencilCanvas: UIViewRepresentable {
    let model: AppModel
    let controller: CanvasController
    var pencilOnly: Bool
    var laserActive: Bool

    func makeUIView(context: Context) -> CanvasContainer {
        let container = CanvasContainer(coordinator: context.coordinator)
        context.coordinator.attach(container: container)
        controller.coordinator = context.coordinator
        return container
    }

    func updateUIView(_ container: CanvasContainer, context: Context) {
        context.coordinator.setPencilOnly(pencilOnly)
        context.coordinator.setLaserMode(laserActive)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    // MARK: - Container

    final class CanvasContainer: UIView {
        let canvas = PKCanvasView()
        let laser = LaserView()
        let hoverDot = HoverDotView()
        private unowned let coordinator: Coordinator
        private var lastSize: CGSize = .zero
        private var responderConfigured = false

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)

            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            // Keep ink colors literal (PencilKit inverts them in dark mode);
            // the Mac overlay sits on arbitrary screen content.
            canvas.overrideUserInterfaceStyle = .light
            canvas.isScrollEnabled = false
            canvas.minimumZoomScale = 1
            canvas.maximumZoomScale = 1
            addSubview(canvas)

            laser.isHidden = true
            addSubview(laser)

            hoverDot.isHidden = true
            hoverDot.isUserInteractionEnabled = false
            addSubview(hoverDot)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            canvas.frame = bounds
            laser.frame = bounds
            hoverDot.frame = bounds
            if lastSize != .zero, bounds.size != lastSize {
                coordinator.canvasResized(from: lastSize, to: bounds.size)
            }
            lastSize = bounds.size
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !responderConfigured else { return }
            responderConfigured = true
            coordinator.showToolPicker()
            DispatchQueue.main.async { [canvas] in
                canvas.becomeFirstResponder()
            }
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, PKToolPickerObserver {
        private let model: AppModel
        private let journal = StrokeJournal()
        private var container: CanvasContainer?
        private var toolPicker: PKToolPicker?
        private let spy = TouchSpyRecognizer()

        private var laserMode = false
        private var pencilOnly = true

        // Wire state for the stroke currently under the pencil.
        private var currentRecord: WireStrokeRecord?
        private var currentIsEraser = false
        private var drawingChangedDuringGesture = false
        private var suppressDrawingEvents = false

        init(model: AppModel) {
            self.model = model
            super.init()
        }

        var canvas: PKCanvasView? { container?.canvas }

        func attach(container: CanvasContainer) {
            self.container = container
            container.canvas.delegate = self
            container.canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput

            spy.configure(
                onBegan: { [weak self] touch in self?.strokeBegan(touch) },
                onMoved: { [weak self] touches in self?.strokeMoved(touches) },
                onEnded: { [weak self] in self?.strokeEnded() }
            )
            container.canvas.addGestureRecognizer(spy)

            container.laser.onBegin = { [weak self] in self?.laserBegan() }
            container.laser.onPoint = { [weak self] pos, t in self?.laserPoint(pos, t) }
            container.laser.onEnd = { [weak self] in self?.laserEnded() }

            let hover = UIHoverGestureRecognizer(target: self,
                                                 action: #selector(hoverChanged(_:)))
            container.canvas.addGestureRecognizer(hover)

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(undoFired(_:)),
                               name: .NSUndoManagerDidUndoChange, object: nil)
            center.addObserver(self, selector: #selector(redoFired(_:)),
                               name: .NSUndoManagerDidRedoChange, object: nil)
        }

        func showToolPicker() {
            guard let canvas, toolPicker == nil else { return }

            // Full system ink set (same strip as Notes), minus the lasso —
            // lasso edits would be local-only and diverge from the Mac.
            let picker = PKToolPicker(toolItems: [
                PKToolPickerInkingItem(type: .pen),
                PKToolPickerInkingItem(type: .pencil),
                PKToolPickerInkingItem(type: .marker),
                PKToolPickerInkingItem(type: .monoline),
                PKToolPickerInkingItem(type: .fountainPen),
                PKToolPickerInkingItem(type: .watercolor),
                PKToolPickerInkingItem(type: .crayon),
                PKToolPickerEraserItem(type: .bitmap),
                PKToolPickerRulerItem()
            ])
            picker.showsDrawingPolicyControls = false
            picker.addObserver(canvas)
            picker.addObserver(self)
            picker.setVisible(true, forFirstResponder: canvas)
            toolPicker = picker
        }

        func setPencilOnly(_ value: Bool) {
            pencilOnly = value
            spy.pencilOnly = value
            container?.laser.pencilOnly = value
            container?.canvas.drawingPolicy = value ? .pencilOnly : .anyInput
        }

        // MARK: Tool picker

        // Picking any tool in the palette exits laser mode.
        nonisolated func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
            Task { @MainActor in
                self.setLaserMode(false)
            }
        }

        func setLaserMode(_ active: Bool) {
            guard laserMode != active else { return }
            laserMode = active
            container?.laser.isHidden = !active
            if model.laserActive != active {
                model.laserActive = active
            }
        }

        // MARK: Pencil hover — local indicator + cursor on the Mac overlay

        @objc private func hoverChanged(_ gesture: UIHoverGestureRecognizer) {
            guard let canvas, let container else { return }
            switch gesture.state {
            case .began, .changed:
                let loc = gesture.location(in: canvas)
                container.hoverDot.show(at: loc, zOffset: gesture.zOffset)
                let size = canvas.bounds.size
                model.send(.hover(x: min(1, max(0, loc.x / max(1, size.width))),
                                  y: min(1, max(0, loc.y / max(1, size.height))),
                                  active: true))
            default:
                container.hoverDot.hide()
                model.send(.hover(x: 0, y: 0, active: false))
            }
        }

        // MARK: Wire mapping

        private func wireParams() -> (tool: PenTool, color: String, size: Double) {
            if laserMode { return (.laser, "#ff3b30", 6) }
            guard let canvas else { return (.pen, "#0a84ff", 4) }
            if let ink = canvas.tool as? PKInkingTool {
                let light = ink.color.resolvedColor(
                    with: UITraitCollection(userInterfaceStyle: .light))
                let hex = light.hexString
                let width = Double(ink.width)
                switch ink.inkType {
                case .marker, .watercolor:
                    // Translucent wide inks → Mac highlighter (renders at size×3).
                    return (.highlighter, hex, max(1, width / 3))
                default:
                    return (.pen, hex, min(24, max(1, width)))
                }
            }
            if let eraser = canvas.tool as? PKEraserTool {
                // The Mac renders erasers at size×6.
                return (.eraser, "#000000", max(1, Double(eraser.width) / 6))
            }
            return (.pen, "#0a84ff", 4)
        }

        // MARK: Ink stroke streaming (spy recognizer on the PKCanvasView)

        private var strokeStart: TimeInterval = 0

        private func strokeBegan(_ touch: UITouch) {
            guard !laserMode, currentRecord == nil else { return }
            let params = wireParams()
            let id = UUID().uuidString
            strokeStart = touch.timestamp
            currentIsEraser = params.tool == .eraser
            drawingChangedDuringGesture = false

            let begin = WireMessage.strokeBegin(id: id, tool: params.tool,
                                                color: params.color, size: params.size)
            currentRecord = WireStrokeRecord(begin: begin,
                                             end: .strokeEnd(id: id))
            model.send(begin)
            appendPoint(touch, id: id)
        }

        private func strokeMoved(_ touches: [UITouch]) {
            guard let record = currentRecord,
                  case .strokeBegin(let id, _, _, _) = record.begin else { return }
            for t in touches { appendPoint(t, id: id) }
        }

        private func strokeEnded() {
            guard let record = currentRecord else { return }
            currentRecord = nil
            model.send(record.end)
            journal.append(record)

            if currentIsEraser {
                // An eraser pass that touched nothing never enters PencilKit's
                // undo stack — retract it from the Mac too, so undo depths match.
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.drawingChangedDuringGesture else { return }
                    self.model.send(.undo)
                    self.journal.dropLast()
                }
            }
        }

        private func appendPoint(_ touch: UITouch, id: String) {
            guard let canvas, currentRecord != nil else { return }
            let loc = touch.preciseLocation(in: canvas)
            let pressure: Double
            if touch.type == .pencil, touch.maximumPossibleForce > 0 {
                pressure = min(1, max(0.05, Double(touch.force / touch.maximumPossibleForce)))
            } else {
                pressure = 0.5
            }
            let size = canvas.bounds.size
            let msg = WireMessage.strokePoint(
                id: id,
                x: min(1, max(0, loc.x / max(1, size.width))),
                y: min(1, max(0, loc.y / max(1, size.height))),
                pressure: pressure,
                t: (touch.timestamp - strokeStart) * 1000)
            currentRecord?.points.append(msg)
            model.send(msg)
        }

        // MARK: Laser streaming (LaserView on top of the canvas)

        private var laserID: String?
        private var laserActive = false

        private func laserBegan() {
            let id = UUID().uuidString
            laserID = id
            laserActive = true
            let params = wireParams()
            model.send(.strokeBegin(id: id, tool: .laser,
                                    color: params.color, size: params.size))
        }

        private func laserPoint(_ pos: CGPoint, _ t: TimeInterval) {
            guard laserActive, let id = laserID else { return }
            model.send(.strokePoint(id: id, x: pos.x, y: pos.y, pressure: 0.5, t: t))
        }

        private func laserEnded() {
            guard laserActive, let id = laserID else { return }
            laserActive = false
            laserID = nil
            model.send(.strokeEnd(id: id))
        }

        // MARK: Native undo/redo mirroring

        @objc private func undoFired(_ note: Notification) {
            guard let manager = note.object as? UndoManager,
                  manager === canvas?.undoManager else { return }
            if journal.undo() {
                model.send(.undo)
            }
        }

        @objc private func redoFired(_ note: Notification) {
            guard let manager = note.object as? UndoManager,
                  manager === canvas?.undoManager else { return }
            guard let record = journal.redo() else { return }
            model.send(record.begin)
            for p in record.points { model.send(p) }
            model.send(record.end)
        }

        // MARK: Commands (top bar buttons)

        func performUndo() {
            canvas?.undoManager?.undo()
        }

        func performRedo() {
            canvas?.undoManager?.redo()
        }

        func performClear() {
            guard let canvas else { return }
            suppressDrawingEvents = true
            canvas.drawing = PKDrawing()
            canvas.undoManager?.removeAllActions()
            suppressDrawingEvents = false
            journal.clear()
            model.send(.clear)
        }

        // MARK: PKCanvasViewDelegate

        nonisolated func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            Task { @MainActor in
                guard !self.suppressDrawingEvents else { return }
                self.drawingChangedDuringGesture = true
            }
        }

        // MARK: Canvas resize

        func canvasResized(from old: CGSize, to new: CGSize) {
            guard let canvas, old.width > 0, old.height > 0 else { return }
            // Keep local content aligned with the Mac, which re-renders its
            // normalized strokes at the new size.
            suppressDrawingEvents = true
            let t = CGAffineTransform(scaleX: new.width / old.width,
                                      y: new.height / old.height)
            canvas.drawing = canvas.drawing.transformed(using: t)
            suppressDrawingEvents = false
        }
    }
}

// MARK: - Controller (bridges SwiftUI buttons to the coordinator)

@MainActor
final class CanvasController {
    weak var coordinator: PencilCanvas.Coordinator?

    func undo() { coordinator?.performUndo() }
    func redo() { coordinator?.performRedo() }
    func clear() { coordinator?.performClear() }
}

// MARK: - Hover indicator

// Small ring following the Pencil while it hovers; shrinks as the tip
// approaches the glass (zOffset 1 → far, 0 → touching).
final class HoverDotView: UIView {
    private let ring = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        ring.fillColor = nil
        ring.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        ring.lineWidth = 1.5
        ring.shadowColor = UIColor.black.cgColor
        ring.shadowOpacity = 0.4
        ring.shadowRadius = 2
        ring.shadowOffset = .zero
        layer.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(at point: CGPoint, zOffset: CGFloat) {
        isHidden = false
        let radius = 4 + min(1, max(0, zOffset)) * 8
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.path = UIBezierPath(
            ovalIn: CGRect(x: point.x - radius, y: point.y - radius,
                           width: radius * 2, height: radius * 2)).cgPath
        CATransaction.commit()
    }

    func hide() {
        isHidden = true
    }
}

// MARK: - Touch spy

// A gesture recognizer that never recognizes: it observes the raw touch
// stream (coalesced points, pressure, pencil type) while PKCanvasView keeps
// full ownership of drawing. `delegate` allows simultaneous recognition so
// PencilKit's own drawing recognizer doesn't kill it mid-stroke.
final class TouchSpyRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var pencilOnly = true

    private var onBegan: ((UITouch) -> Void)?
    private var onMoved: (([UITouch]) -> Void)?
    private var onEnded: (() -> Void)?
    private var activeTouch: UITouch?

    func configure(onBegan: @escaping (UITouch) -> Void,
                   onMoved: @escaping ([UITouch]) -> Void,
                   onEnded: @escaping () -> Void) {
        self.onBegan = onBegan
        self.onMoved = onMoved
        self.onEnded = onEnded
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard activeTouch == nil else { return }
        let touch: UITouch?
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            touch = pencil
        } else {
            touch = pencilOnly ? nil : touches.first
        }
        guard let touch else { return }
        activeTouch = touch
        onBegan?(touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let active = activeTouch, touches.contains(active) else { return }
        onMoved?(event.coalescedTouches(for: active) ?? [active])
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    private func finish(_ touches: Set<UITouch>) {
        guard let active = activeTouch, touches.contains(active) else { return }
        activeTouch = nil
        onEnded?()
    }

    override func reset() {
        super.reset()
        activeTouch = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
