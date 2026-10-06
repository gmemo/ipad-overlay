import Foundation

// Records every wire stroke sent to the Mac so native PencilKit undo/redo can
// be mirrored: undo → send {undo}; redo → replay the recorded stroke. The Mac
// keeps strokes in arrival order and {undo} pops the last one, so mirroring
// stays consistent as long as this journal matches what was sent.
struct WireStrokeRecord {
    let begin: WireMessage
    var points: [WireMessage] = []
    let end: WireMessage
}

final class StrokeJournal {
    private(set) var records: [WireStrokeRecord] = []
    private var cursor = 0 // records[0..<cursor] are live on the Mac

    func append(_ record: WireStrokeRecord) {
        if cursor < records.count {
            records.removeSubrange(cursor...)
        }
        records.append(record)
        cursor = records.count
    }

    // Returns true if there was a live stroke to undo.
    func undo() -> Bool {
        guard cursor > 0 else { return false }
        cursor -= 1
        return true
    }

    // Returns the stroke to replay, if any.
    func redo() -> WireStrokeRecord? {
        guard cursor < records.count else { return nil }
        let record = records[cursor]
        cursor += 1
        return record
    }

    // Drops the most recent live record entirely (blank eraser strokes that
    // never made it into PencilKit's undo stack).
    func dropLast() {
        guard cursor > 0 else { return }
        cursor -= 1
        records.remove(at: cursor)
    }

    func clear() {
        records.removeAll()
        cursor = 0
    }
}
