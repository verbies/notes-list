import UIKit

/// The last couple of minutes of touches, exactly as iOS handed them to us, kept in memory only.
/// It's how we find out whether a missing letter was a touch iOS never sent or one we got wrong.
enum TouchLog {
    struct Entry { var at: TimeInterval; var lag: Double; var from: Character; var what: Character; var id: Int; var x: Double; var y: Double; var note: String }
    private(set) static var entries: [Entry] = []
    private static var ids: [ObjectIdentifier: Int] = [:]
    private static var next = 0

    /// from: r = gesture reader, v = view, k = what we did. what: + down, - up, x cancelled
    static func add(_ t: UITouch, in v: UIView, from: Character, _ what: Character) {
        let o = ObjectIdentifier(t)
        if what == "+", from == "r" || ids[o] == nil { next += 1; ids[o] = next }
        let p = t.location(in: v)
        push(Entry(at: t.timestamp, lag: CACurrentMediaTime() - t.timestamp, from: from, what: what, id: ids[o] ?? 0, x: p.x, y: p.y, note: ""))
        if from == "v", what != "+" { ids[o] = nil }
    }
    static func note(_ s: String) {
        push(Entry(at: CACurrentMediaTime(), lag: 0, from: "k", what: "=", id: 0, x: 0, y: 0, note: s))
    }
    private static func push(_ e: Entry) {
        if entries.count > 1500 { entries.removeFirst(500) }
        entries.append(e)
    }
    static func clear() { entries = [] }
    static func text() -> String {
        guard let t0 = entries.first?.at else { return "" }
        return entries.map { e in
            e.from == "k" ? String(format: "%.3f k %@", e.at - t0, e.note)
                : String(format: "%.3f %@%@%d %.0f,%.0f lag%.0f", e.at - t0, String(e.from), String(e.what), e.id, e.x, e.y, e.lag * 1000)
        }.joined(separator: "; ")
    }
}
