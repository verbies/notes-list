import UIKit
import UserNotifications
import ActivityKit
import WidgetKit

// MARK: Messages from the web app (window.webkit.messageHandlers.native)

struct NotifPrefs: Codable {
    var items = true
    var lead = 0          // minutes before the due time
    var timer = true
    var live = true

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        items = (try? c.decode(Bool.self, forKey: .items)) ?? true
        lead = (try? c.decode(Int.self, forKey: .lead)) ?? 0
        timer = (try? c.decode(Bool.self, forKey: .timer)) ?? true
        live = (try? c.decode(Bool.self, forKey: .live)) ?? true
    }

    static var saved: NotifPrefs {
        get {
            guard let d = UserDefaults.standard.data(forKey: "notifPrefs"),
                  let p = try? JSONDecoder().decode(NotifPrefs.self, from: d) else { return NotifPrefs() }
            return p
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "notifPrefs") }
    }
}

struct BridgeSync: Decodable {
    var items: [SharedItem]
    var clips: [SharedClip]
    var kb: SharedKB
    var notif: NotifPrefs
    var look: SharedLook
}

struct BridgeTimer: Decodable {
    struct Seg: Decodable { var title: String; var min: Double }
    var run: Bool
    var fin: Bool
    var endAt: Double?
    var rem: Double?
    var total: Double
    var idx: Int
    var title: String
    var queue: [Seg]
    var accent: String
    var bg: String
    var name: String
}

enum Bridge {
    static func decode<T: Decodable>(_ type: T.Type, _ any: Any?) -> T? {
        guard let any, JSONSerialization.isValidJSONObject(any),
              let d = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: d) }
        catch { NSLog("Notes bridge: couldn't read \(T.self): \(error)"); return nil }
    }

    private static var lastWidgetHash = 0
    static var lastTimer: BridgeTimer?

    static func handleSync(_ body: Any?) {
        guard let s = decode(BridgeSync.self, body) else { return }
        NotifPrefs.saved = s.notif

        // Keyboard: paste items and grid settings
        SharedStore.write(s.clips, "clips.json")
        SharedStore.write(s.kb, "kb.json")
        SharedStore.write(s.look, "look.json")

        // Widgets: open items, soonest first (untimed items after, pinned ones first among them)
        let sorted = s.items.sorted { a, b in
            switch (a.due, b.due) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.pinned && !b.pinned
            }
        }
        let wd = WidgetData(items: Array(sorted.prefix(30)), look: s.look, updated: Date().timeIntervalSince1970 * 1000)
        var h = Hasher(); h.combine(wd.items); h.combine(s.look.accent); h.combine(s.look.bg); h.combine(s.look.card)
        let hash = h.finalize()
        SharedStore.write(wd, "widget.json")
        if hash != lastWidgetHash { lastWidgetHash = hash; WidgetCenter.shared.reloadAllTimelines() }

        Notifier.scheduleItems(s.items, prefs: s.notif)
        if let t = lastTimer { Notifier.scheduleTimer(t, prefs: s.notif) }
        Task { @MainActor in LiveTimer.update(lastTimer, prefs: s.notif) }
    }

    static func handleTimer(_ body: Any?) {
        let t: BridgeTimer? = (body is NSNull || body == nil) ? nil : decode(BridgeTimer.self, body)
        lastTimer = t
        let prefs = NotifPrefs.saved
        Notifier.scheduleTimer(t, prefs: prefs)
        Task { @MainActor in LiveTimer.update(t, prefs: prefs) }
    }
}

// MARK: Routing (widgets, quick actions, Siri, notification taps → the web app)

final class AppRouter {
    static let shared = AppRouter()
    weak var web: WebViewController?
    private(set) var pendingRoute: String?

    func open(_ route: String) {
        if let w = web, w.isReady { w.deliver(route: route) } else { pendingRoute = route }
    }
    func takeRoute() -> String? { defer { pendingRoute = nil }; return pendingRoute }

    /// notesapp://item/123 → "item/123"
    static func route(from url: URL) -> String? {
        guard url.scheme == "notesapp" else { return nil }
        let host = url.host ?? ""
        let path = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let r = path.isEmpty ? host : "\(host)/\(path)"
        return r.isEmpty ? nil : r
    }
}

extension Notification.Name {
    static let notesOps = Notification.Name("NotesOpsQueued")
}

// MARK: Notifications

enum Notifier {
    static let center = UNUserNotificationCenter.current()
    private static let timerIDs = (0..<24).map { "timer-\($0)" }

    static func registerCategories() {
        let done = UNNotificationAction(identifier: "DONE", title: "Done", options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let snooze = UNNotificationAction(identifier: "SNOOZE", title: "In 10 minutes", options: [], icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath"))
        let item = UNNotificationCategory(identifier: "ITEM", actions: [done, snooze], intentIdentifiers: [], options: [])
        let timer = UNNotificationCategory(identifier: "TIMER", actions: [], intentIdentifiers: [], options: [])
        center.setNotificationCategories([item, timer])
    }

    /// Asks once; afterwards reports whether alerts are allowed.
    static func withPermission(_ then: @escaping (Bool) -> Void) {
        center.getNotificationSettings { s in
            switch s.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in then(ok) }
            case .denied: then(false)
            default: then(true)
            }
        }
    }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f
    }()

    static func scheduleItems(_ items: [SharedItem], prefs: NotifPrefs) {
        let defaults = UserDefaults.standard
        let old = defaults.stringArray(forKey: "itemNotifIDs") ?? []
        center.removePendingNotificationRequests(withIdentifiers: old)
        if !defaults.bool(forKey: "cleanedOnce") {      // first run: clear anything left from older builds
            defaults.set(true, forKey: "cleanedOnce")
            center.getPendingNotificationRequests { reqs in
                center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("item-") })
            }
        }
        guard prefs.items else { defaults.set([String](), forKey: "itemNotifIDs"); return }

        let now = Date()
        let lead = TimeInterval(max(0, prefs.lead) * 60)
        var list: [(SharedItem, Date)] = []
        for it in items {
            guard let due = it.dueDate else { continue }
            let step: TimeInterval = it.rep == "daily" ? 86_400 : it.rep == "weekly" ? 604_800 : 0
            let count = it.rep == "daily" ? 7 : it.rep == "weekly" ? 4 : 1
            var d = due
            if step > 0 { while d.addingTimeInterval(-lead) <= now { d.addTimeInterval(step) } }
            for k in 0..<count {
                let occ = d.addingTimeInterval(step * Double(k))
                if occ.addingTimeInterval(-lead) > now.addingTimeInterval(1) { list.append((it, occ)) }
            }
        }
        list.sort { $0.1 < $1.1 }

        var ids: [String] = []
        for (it, due) in list.prefix(56) {
            let c = UNMutableNotificationContent()
            c.title = it.title.isEmpty ? "Reminder" : it.title
            let at = timeFmt.string(from: due)
            if lead > 0 { c.body = it.body.isEmpty ? "In \(prefs.lead >= 60 ? "1 hour" : "\(prefs.lead) minutes") · \(at)" : "\(at) · \(it.body)" }
            else { c.body = it.body.isEmpty ? "Due now" : it.body }
            c.sound = .default
            c.categoryIdentifier = "ITEM"
            c.threadIdentifier = "items"
            c.userInfo = ["id": NSNumber(value: it.id), "due": due.timeIntervalSince1970 * 1000]
            let fire = due.addingTimeInterval(-lead)
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            let id = "item-\(it.id)-\(Int(due.timeIntervalSince1970))"
            center.add(UNNotificationRequest(identifier: id, content: c,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            ids.append(id)
        }
        defaults.set(ids, forKey: "itemNotifIDs")
    }

    /// One alert at the end of each task in the running timer.
    static func scheduleTimer(_ t: BridgeTimer?, prefs: NotifPrefs) {
        center.removePendingNotificationRequests(withIdentifiers: timerIDs)
        guard prefs.timer, let t, t.run, !t.fin, var end = t.endAt else { return }
        let now = Date().timeIntervalSince1970 * 1000
        var k = t.idx, n = 0
        let totalMin = t.queue.reduce(0) { $0 + $1.min }
        while k < t.queue.count, n < timerIDs.count {
            if k > t.idx { end += t.queue[k].min * 60_000 }
            if end > now + 500 {
                let c = UNMutableNotificationContent()
                let name = t.queue[k].title.isEmpty ? "Timer" : t.queue[k].title
                if k + 1 < t.queue.count {
                    let next = t.queue[k + 1].title.isEmpty ? "Next task" : t.queue[k + 1].title
                    c.title = "Up next: \(next)"
                    c.body = "\(name) is done · \(Int(t.queue[k + 1].min)) min"
                } else {
                    c.title = t.queue.count > 1 ? "Session complete" : "Time's up"
                    c.body = t.queue.count > 1 ? "\(Int(totalMin)) min focused · \(t.queue.count) tasks" : (t.queue[k].title.isEmpty ? "\(Int(t.queue[k].min)) min focused" : "\(name) · \(Int(t.queue[k].min)) min")
                }
                c.sound = .default
                c.categoryIdentifier = "TIMER"
                c.threadIdentifier = "timer"
                c.interruptionLevel = .timeSensitive
                let trig = UNTimeIntervalNotificationTrigger(timeInterval: max(1, (end - now) / 1000), repeats: false)
                center.add(UNNotificationRequest(identifier: timerIDs[n], content: c, trigger: trig))
                n += 1
            }
            k += 1
        }
    }

    /// Done / snooze / tap on a notification
    static func handle(_ response: UNNotificationResponse) {
        let info = response.notification.request.content.userInfo
        let cat = response.notification.request.content.categoryIdentifier
        let id = (info["id"] as? NSNumber)?.int64Value
        switch response.actionIdentifier {
        case "DONE":
            if let id { SharedStore.addOp(["op": "done", "id": NSNumber(value: id)]) }
            NotificationCenter.default.post(name: .notesOps, object: nil)
        case "SNOOZE":
            guard let id else { return }
            let until = Date().addingTimeInterval(600)
            SharedStore.addOp(["op": "snooze", "id": NSNumber(value: id), "until": until.timeIntervalSince1970 * 1000])
            let c = response.notification.request.content.mutableCopy() as! UNMutableNotificationContent
            c.body = c.body == "Due now" ? "Snoozed reminder" : c.body
            center.add(UNNotificationRequest(identifier: "item-\(id)-snz", content: c,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false)))
            var ids = UserDefaults.standard.stringArray(forKey: "itemNotifIDs") ?? []
            ids.append("item-\(id)-snz"); UserDefaults.standard.set(ids, forKey: "itemNotifIDs")
            NotificationCenter.default.post(name: .notesOps, object: nil)
        case UNNotificationDefaultActionIdentifier:
            if cat == "TIMER" { AppRouter.shared.open("timer") }
            else if let id { AppRouter.shared.open("item/\(id)") }
        default: break
        }
    }
}

// MARK: Live Activity (Lock Screen + Dynamic Island)

@MainActor
enum LiveTimer {
    static func update(_ t: BridgeTimer?, prefs: NotifPrefs) {
        guard prefs.live, let t, ActivityAuthorizationInfo().areActivitiesEnabled else {
            Task { await endAll() }
            return
        }
        let now = Date()
        let total = max(1, t.total / 1000)
        let end: Date, remaining: Double
        if t.run, let e = t.endAt {
            end = Date(timeIntervalSince1970: e / 1000); remaining = max(0, end.timeIntervalSince(now))
        } else {
            remaining = max(0, (t.rem ?? 0) / 1000); end = now.addingTimeInterval(remaining)
        }
        let next = t.idx + 1 < t.queue.count ? t.queue[t.idx + 1].title : ""
        let state = TimerAttributes.ContentState(
            title: t.title, start: end.addingTimeInterval(-total), end: end,
            paused: !t.run && !t.fin, remaining: t.fin ? 0 : remaining, total: total,
            seg: t.idx + 1, segs: t.queue.count, finished: t.fin, next: next)
        let content = ActivityContent(state: state, staleDate: nil, relevanceScore: 100)

        Task {
            let current = Activity<TimerAttributes>.activities.first
            if let a = current, a.attributes.accent == t.accent, a.attributes.name == t.name {
                if t.fin { await a.end(content, dismissalPolicy: .after(now.addingTimeInterval(15 * 60))) }
                else { await a.update(content) }
                return
            }
            await endAll()
            guard !t.fin else { return }
            do {
                _ = try Activity.request(attributes: TimerAttributes(accent: t.accent, bg: t.bg, name: t.name),
                                         content: content, pushType: nil)
            } catch { NSLog("Notes: Live Activity didn't start: \(error)") }
        }
    }

    static func endAll() async {
        for a in Activity<TimerAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
