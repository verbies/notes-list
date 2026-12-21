import Foundation

/// Files the app, the widgets and the keyboard share through the App Group container.
/// The web app stays the owner of your data: everything here is a copy it sends, plus a
/// queue of small "ops" (done, snooze, add, new paste item) that the app hands back to it.
enum SharedStore {
    static let group = "group.com.verbies.notes"

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static func url(_ name: String) -> URL? { container?.appendingPathComponent(name) }

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let u = url(name), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func write<T: Encodable>(_ value: T, _ name: String) {
        guard let u = url(name), let d = try? JSONEncoder().encode(value) else { return }
        try? d.write(to: u, options: .atomic)
    }

    // MARK: Ops queue: one file per op, so separate processes never overwrite each other

    private static var opsDir: URL? {
        guard let c = container else { return nil }
        let d = c.appendingPathComponent("ops", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func addOp(_ op: [String: Any]) {
        guard let d = opsDir, let data = try? JSONSerialization.data(withJSONObject: op) else { return }
        let name = String(format: "%015.0f-%@.json", Date().timeIntervalSince1970 * 1000, UUID().uuidString)
        try? data.write(to: d.appendingPathComponent(name), options: .atomic)
    }

    static func takeOps() -> [[String: Any]] {
        guard let d = opsDir,
              let files = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)
        else { return [] }
        var out: [[String: Any]] = []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { out.append(obj) }
            try? FileManager.default.removeItem(at: f)
        }
        return out
    }

    static var hasOps: Bool {
        guard let d = opsDir, let f = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return false }
        return f.contains { $0.hasSuffix(".json") }
    }
}

// MARK: Shared models

struct SharedItem: Codable, Hashable {
    var id: Int64
    var title: String
    var body: String
    var due: Double?          // epoch milliseconds
    var pinned: Bool
    var rep: String

    var dueDate: Date? { due.map { Date(timeIntervalSince1970: $0 / 1000) } }

    init(id: Int64, title: String, body: String = "", due: Double? = nil, pinned: Bool = false, rep: String = "") {
        self.id = id; self.title = title; self.body = body; self.due = due; self.pinned = pinned; self.rep = rep
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        if let i = try? c.decode(Int64.self, forKey: .id) { id = i }
        else { id = Int64(try c.decode(Double.self, forKey: .id)) }
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        body = (try? c.decode(String.self, forKey: .body)) ?? ""
        due = try? c.decodeIfPresent(Double.self, forKey: .due)
        pinned = (try? c.decode(Bool.self, forKey: .pinned)) ?? false
        rep = (try? c.decode(String.self, forKey: .rep)) ?? ""
    }
}

struct SharedClip: Codable, Hashable {
    var id: String
    var title: String
    var text: String
}

struct SharedKB: Codable, Equatable {
    var style = "card"       // pill, card, outline, accent
    var cols = 2
    var size = "m"           // s, m, l
    var preview = true
    var tap = "type"         // type, copy
    var sugg = true
    var haptic = true

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(String.self, forKey: .style)) ?? style
        cols = max(1, min(4, (try? c.decode(Int.self, forKey: .cols)) ?? cols))
        size = (try? c.decode(String.self, forKey: .size)) ?? size
        preview = (try? c.decode(Bool.self, forKey: .preview)) ?? preview
        tap = (try? c.decode(String.self, forKey: .tap)) ?? tap
        sugg = (try? c.decode(Bool.self, forKey: .sugg)) ?? sugg
        haptic = (try? c.decode(Bool.self, forKey: .haptic)) ?? haptic
    }
}

struct SharedLook: Codable, Equatable {
    var accent = "#94a6ff"
    var bg = "#101113"
    var card = "#1c1d21"
    var text = "#f2f2f4"
    var sub = "#9a9aa1"
    var time: String? = nil
    var overdue: String? = "#f0b25a"

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        accent = (try? c.decode(String.self, forKey: .accent)) ?? accent
        bg = (try? c.decode(String.self, forKey: .bg)) ?? bg
        card = (try? c.decode(String.self, forKey: .card)) ?? card
        text = (try? c.decode(String.self, forKey: .text)) ?? text
        sub = (try? c.decode(String.self, forKey: .sub)) ?? sub
        time = try? c.decodeIfPresent(String.self, forKey: .time)
        overdue = (try? c.decodeIfPresent(String.self, forKey: .overdue)) ?? overdue
    }
}

struct WidgetData: Codable {
    var items: [SharedItem]
    var look: SharedLook
    var updated: Double
}

/// "#rrggbb" or "#rgb" → components 0...1
func hexRGB(_ hex: String?) -> (Double, Double, Double)? {
    guard var h = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
    if h.hasPrefix("#") { h.removeFirst() }
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return nil }
    return (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
}
