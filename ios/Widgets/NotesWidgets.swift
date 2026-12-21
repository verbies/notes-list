import WidgetKit
import SwiftUI
import AppIntents

@main
struct NotesWidgetBundle: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
        QuickWidget()
        TimerLiveActivity()
    }
}

extension Color {
    init(hex: String?, fallback: Color) {
        if let (r, g, b) = hexRGB(hex) { self = Color(red: r, green: g, blue: b) } else { self = fallback }
    }
}

struct Palette {
    let bg, card, text, sub, accent, time, overdue: Color
    init(_ l: SharedLook) {
        bg = Color(hex: l.bg, fallback: .black)
        card = Color(hex: l.card, fallback: Color(white: 0.12))
        text = Color(hex: l.text, fallback: .white)
        sub = Color(hex: l.sub, fallback: .gray)
        accent = Color(hex: l.accent, fallback: .blue)
        time = Color(hex: l.time ?? l.sub, fallback: .gray)
        overdue = Color(hex: l.overdue, fallback: .orange)
    }
}

// MARK: Data

struct UpNextEntry: TimelineEntry {
    let date: Date
    let items: [SharedItem]
    let look: SharedLook
}

private func loadWidgetData() -> WidgetData? { SharedStore.read(WidgetData.self, "widget.json") }

private let sampleItems: [SharedItem] = {
    let n = Date().timeIntervalSince1970 * 1000
    return [SharedItem(id: 1, title: "Call pharmacy about refill", due: n + 3_600_000),
            SharedItem(id: 2, title: "Send Q4 invoice", due: n + 5 * 3_600_000),
            SharedItem(id: 3, title: "Water the plants", due: n + 20 * 3_600_000, rep: "daily"),
            SharedItem(id: 4, title: "Grocery run", pinned: true)]
}()

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry {
        UpNextEntry(date: Date(), items: sampleItems, look: SharedLook())
    }

    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) {
        let d = loadWidgetData()
        let items = (d?.items.isEmpty ?? true) && context.isPreview ? sampleItems : (d?.items ?? [])
        completion(UpNextEntry(date: Date(), items: items, look: d?.look ?? SharedLook()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        let d = loadWidgetData()
        let items = d?.items ?? []
        let look = d?.look ?? SharedLook()
        let now = Date()
        // A new entry at each due time, so items turn "overdue" on time
        let dues = items.compactMap(\.dueDate).filter { $0 > now && $0 < now.addingTimeInterval(12 * 3600) }.sorted()
        var entries = [UpNextEntry(date: now, items: items, look: look)]
        for t in dues.prefix(12) { entries.append(UpNextEntry(date: t, items: items, look: look)) }
        let next = min(now.addingTimeInterval(30 * 60), Calendar.current.startOfDay(for: now).addingTimeInterval(86_400 + 60))
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

/// "3:00 PM", "Tomorrow 9 AM", "Fri 9:00 AM"
func whenText(_ d: Date, now: Date) -> String {
    let cal = Calendar.current
    let t = d.formatted(date: .omitted, time: .shortened)
    if cal.isDate(d, inSameDayAs: now) { return t }
    if let tm = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: tm) { return "Tomorrow \(t)" }
    if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "Yesterday \(t)" }
    if d > now && d < now.addingTimeInterval(6 * 86_400) { return d.formatted(.dateTime.weekday(.abbreviated)) + " \(t)" }
    return d.formatted(.dateTime.month(.abbreviated).day()) + " \(t)"
}

// MARK: Up Next widget

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpNext", provider: UpNextProvider()) { entry in
            UpNextView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("Your next items, with a tap to check them off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct UpNextView: View {
    let entry: UpNextEntry
    @Environment(\.widgetFamily) private var family

    private var p: Palette { Palette(entry.look) }
    private var isAccessory: Bool { [.accessoryCircular, .accessoryInline, .accessoryRectangular].contains(family) }

    var body: some View {
        content
            .containerBackground(for: .widget) { isAccessory ? Color.clear : p.bg }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .systemSmall: list(max: 3, checks: false).widgetURL(URL(string: "notesapp://list"))
        case .systemLarge: list(max: 8, checks: true)
        default: list(max: 3, checks: true)
        }
    }

    private var nextTimed: SharedItem? { entry.items.first { $0.dueDate != nil } }
    private var dueToday: Int {
        let end = Calendar.current.startOfDay(for: entry.date).addingTimeInterval(86_400)
        return entry.items.filter { ($0.dueDate ?? .distantFuture) < end }.count
    }

    private var inline: some View {
        Group {
            if let i = nextTimed, let d = i.dueDate { Text("\(i.title) · \(whenText(d, now: entry.date))") }
            else { Text(entry.items.isEmpty ? "All clear" : "\(entry.items.count) open") }
        }
        .widgetURL(URL(string: "notesapp://list"))
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: "checklist").font(.system(size: 13, weight: .semibold))
                Text("\(dueToday)").font(.system(size: 20, weight: .semibold, design: .rounded))
            }
        }
        .widgetURL(URL(string: "notesapp://list"))
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let i = nextTimed ?? entry.items.first {
                Text(i.dueDate.map { ($0 < entry.date ? "Overdue · " : "Next · ") + whenText($0, now: entry.date) } ?? "Up next")
                    .font(.system(size: 12, weight: .semibold)).widgetAccentable()
                Text(i.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
            } else {
                Text("Up next").font(.system(size: 12, weight: .semibold)).widgetAccentable()
                Text("All clear").font(.system(size: 15, weight: .medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: nextTimed.map { "notesapp://item/\($0.id)" } ?? "notesapp://list"))
    }

    private func list(max: Int, checks: Bool) -> some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 7 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Up next").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.accent)
                Spacer()
                if !entry.items.isEmpty {
                    Text("\(entry.items.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(p.sub)
                }
                if family != .systemSmall {
                    Link(destination: URL(string: "notesapp://new")!) {
                        Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(p.accent)
                            .frame(width: 26, height: 26).background(p.accent.opacity(0.16), in: Circle())
                    }
                }
            }
            if entry.items.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: "checkmark.circle").font(.system(size: 22)).foregroundStyle(p.accent)
                    Text("All clear").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.text)
                    Text("Nothing left on your list").font(.system(size: 12)).foregroundStyle(p.sub)
                }
                Spacer()
            } else {
                ForEach(entry.items.prefix(max), id: \.id) { item in
                    row(item, check: checks)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ i: SharedItem, check: Bool) -> some View {
        HStack(spacing: 10) {
            if check {
                Button(intent: CompleteItemIntent(id: String(i.id))) {
                    Circle().strokeBorder(p.sub.opacity(0.7), lineWidth: 1.5).frame(width: 20, height: 20)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if check { Link(destination: URL(string: "notesapp://item/\(i.id)")!) { label(i) } }
            else { label(i) }
        }
    }

    private func label(_ i: SharedItem) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(i.title.isEmpty ? "Untitled" : i.title)
                    .font(.system(size: family == .systemSmall ? 13 : 14, weight: .medium))
                    .foregroundStyle(p.text).lineLimit(1)
                if let d = i.dueDate {
                    HStack(spacing: 3) {
                        if !i.rep.isEmpty { Image(systemName: "repeat").font(.system(size: 9, weight: .semibold)) }
                        Text(whenText(d, now: entry.date))
                    }
                    .font(.system(size: 11.5)).foregroundStyle(d < entry.date ? p.overdue : p.time).lineLimit(1)
                } else if i.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(p.sub)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Check-off button on the widget: queues it for the app and hides it from the widget right away
struct CompleteItemIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete Item"
    static var isDiscoverable = false

    @Parameter(title: "Item")
    var itemID: String

    init() {}
    init(id: String) { itemID = id }

    func perform() async throws -> some IntentResult {
        guard let id = Int64(itemID) else { return .result() }
        SharedStore.addOp(["op": "done", "id": NSNumber(value: id)])
        if var d = SharedStore.read(WidgetData.self, "widget.json"), let k = d.items.firstIndex(where: { $0.id == id }) {
            let it = d.items[k]
            if !it.rep.isEmpty, var due = it.due {
                let step: Double = it.rep == "daily" ? 86_400_000 : 604_800_000
                let now = Date().timeIntervalSince1970 * 1000
                repeat { due += step } while due < now
                d.items[k].due = due
                d.items.sort { ($0.due ?? .infinity) < ($1.due ?? .infinity) }
            } else {
                d.items.remove(at: k)
            }
            SharedStore.write(d, "widget.json")
        }
        return .result()
    }
}

// MARK: Quick actions widget

struct QuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Quick", provider: UpNextProvider()) { entry in
            QuickView(entry: entry)
        }
        .configurationDisplayName("Quick Actions")
        .description("Jump straight to a new item, a timer or your notepad.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct QuickView: View {
    let entry: UpNextEntry
    @Environment(\.widgetFamily) private var family
    private var p: Palette { Palette(entry.look) }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "plus").font(.system(size: 22, weight: .semibold))
                }
                .widgetURL(URL(string: "notesapp://new"))
            case .systemSmall:
                VStack(alignment: .leading) {
                    Image(systemName: "plus").font(.system(size: 22, weight: .bold)).foregroundStyle(p.bg)
                        .frame(width: 46, height: 46).background(p.accent, in: Circle())
                    Spacer()
                    Text("New item").font(.system(size: 16, weight: .semibold)).foregroundStyle(p.text)
                    Text("\(entry.items.count) open").font(.system(size: 12)).foregroundStyle(p.sub)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetURL(URL(string: "notesapp://new"))
            default:
                HStack(spacing: 10) {
                    button("New item", "plus", "new", filled: true)
                    button("Timer", "hourglass", "timer")
                    button("Notepad", "note.text", "notepad")
                }
            }
        }
        .containerBackground(for: .widget) { family == .accessoryCircular ? Color.clear : p.bg }
    }

    private func button(_ title: String, _ icon: String, _ route: String, filled: Bool = false) -> some View {
        Link(destination: URL(string: "notesapp://\(route)")!) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(filled ? p.bg : p.accent)
                    .frame(width: 44, height: 44)
                    .background(filled ? p.accent : p.accent.opacity(0.16), in: Circle())
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(p.text)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}
