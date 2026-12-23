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

final class StrokeJournal<Drawing: Equatable> {
    private struct Entry {
        let stroke: WireStrokeRecord
        // A pass over blank space is a stroke on the Mac, but does not
        // create an undo step in PencilKit.
        var blankPasses = 0
    }

    private var records: [Entry] = []
    private var pendingEraser: (stroke: WireStrokeRecord, before: Drawing)?
    private var cursor = 0 // records[0..<cursor] are live on the Mac

    func finish(_ record: WireStrokeRecord, eraserStart: Drawing?) {
        if let before = eraserStart {
            pendingEraser = (record, before)
        } else {
            append(record)
        }
    }

    // PencilKit can commit an erase after touchesEnded. Compare snapshots
    // at the next edit boundary, never by racing a delayed delegate callback.
    // This only updates history: a pen lift must never undo anything remotely.
    func settleEraser(in drawing: @autoclosure () -> Drawing) {
        guard let pending = pendingEraser else { return }
        pendingEraser = nil
        if pending.before != drawing() {
            append(pending.stroke)
        } else if cursor > 0 {
            records[cursor - 1].blankPasses += 1
        }
    }

    private func append(_ record: WireStrokeRecord) {
        if cursor < records.count {
            records.removeSubrange(cursor...)
        }
        records.append(Entry(stroke: record))
        cursor = records.count
    }

    // Pop any trailing blank passes only when the user actually undoes
    // the preceding edit. They don't belong on the redo stack.
    func undoCount() -> Int {
        guard cursor > 0 else { return 0 }
        cursor -= 1
        let count = records[cursor].blankPasses + 1
        records[cursor].blankPasses = 0
        return count
    }

    // Returns the stroke to replay, if any.
    func redo() -> WireStrokeRecord? {
        guard cursor < records.count else { return nil }
        let record = records[cursor].stroke
        cursor += 1
        return record
    }

    func clear() {
        pendingEraser = nil
        records.removeAll()
        cursor = 0
    }
}
