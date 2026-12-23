import AppKit

// Exercise the iPad journal and the Mac renderer without a device.
// A revision number stands in for PKDrawing to simulate a delayed commit.
@main struct EraserRegression {
    @MainActor static func main() {
        let view = OverlayCanvasView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.editMode = false
        let journal = StrokeJournal<Int>()
        var drawing = 0

        func send(_ event: WireMessage) {
            let data = try! JSONEncoder().encode(event)
            view.handle(try! JSONDecoder().decode(WireMessage.self, from: data))
        }

        func opaque(_ x: Int) -> Bool {
            let ctx = CGContext(
                data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            return ctx.data!.assumingMemoryBound(to: UInt8.self)[800 * 50 + 4 * x + 3] > 128
        }

        func stroke(_ tool: PenTool, at x: Double, changed: Bool) {
            journal.settleEraser(in: drawing)
            let id = UUID().uuidString
            let start = tool == .eraser ? drawing : nil
            let record = WireStrokeRecord(
                begin: .strokeBegin(id: id, tool: tool, color: "#0a84ff", size: 5),
                points: [.strokePoint(id: id, x: x, y: 0.5, pressure: 1, t: 0)], end: .strokeEnd(id: id)
            )
            send(record.begin)
            record.points.forEach(send)
            send(record.end)
            journal.finish(record, eraserStart: start)
            // No change notification before lift. The native drawing commits afterwards.
            if changed { drawing += 1 }
        }

        func undo(_ n: Int) {
            journal.settleEraser(in: drawing)
            let count = journal.undoCount()
            precondition(n == count)
            for _ in 0..<count { send(.undo) }
            if n > 0 { drawing -= 1 }
        }

        func redo() {
            journal.settleEraser(in: drawing)
            let record = journal.redo()!
            send(record.begin)
            record.points.forEach(send)
            send(record.end)
            drawing += 1
        }

        stroke(.pen, at: 0.25, changed: true)
        stroke(.pen, at: 0.75, changed: true)
        precondition(opaque(50) && opaque(150))
        stroke(.eraser, at: 0.25, changed: true)
        precondition(!opaque(50) && opaque(150))
        journal.settleEraser(in: drawing)
        precondition(!opaque(50) && opaque(150))
        print("PASS lift with delayed change: erased area clear, neighbouring ink present")

        undo(1)
        precondition(opaque(50) && opaque(150))
        redo()
        precondition(!opaque(50) && opaque(150))
        print("PASS undo and redo a real erasure")

        stroke(.eraser, at: 0.1, changed: false)
        stroke(.eraser, at: 0.1, changed: false)
        stroke(.pen, at: 0.5, changed: true)
        precondition(!opaque(50) && opaque(100) && opaque(150))
        undo(1)
        precondition(!opaque(50) && !opaque(100) && opaque(150))
        undo(3)
        precondition(opaque(50) && opaque(150))
        stroke(.eraser, at: 0.1, changed: false)
        redo()
        precondition(!opaque(50) && opaque(150))
        redo()
        precondition(!opaque(50) && opaque(100) && opaque(150))
        print("PASS blank passes followed by writing, undo and redo across blank passes")

        stroke(.eraser, at: 0.5, changed: true)
        stroke(.eraser, at: 0.75, changed: true)
        precondition(!opaque(100) && !opaque(150))
        undo(1)
        precondition(!opaque(100) && opaque(150))
        undo(1)
        precondition(opaque(100) && opaque(150))
        stroke(.eraser, at: 0.5, changed: true)
        journal.settleEraser(in: drawing)
        precondition(journal.redo() == nil)
        print("PASS rapid erasers, new edit discards redo")

        stroke(.eraser, at: 0.75, changed: true)
        journal.clear()
        send(.clear)
        drawing = 0
        undo(0)
        precondition(journal.redo() == nil && !opaque(50) && !opaque(100) && !opaque(150))
        stroke(.eraser, at: 0.75, changed: false)
        stroke(.pen, at: 0.75, changed: true)
        undo(1)
        undo(0)
        precondition(!opaque(150))
        print("PASS clear while pending, first action on blank canvas")
    }
}
