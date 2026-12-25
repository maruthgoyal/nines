import EventKit
import Foundation
import UIKit
import UserNotifications

/// The coach's check-ins and workout timers as local notifications, and what happens when any notification is tapped.
/// Texts from your Mac come through Apple instead, and end up in the chat the same way.
@MainActor
final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var onOpen: (() -> Void)?
    /// A kitchen timer was tapped.
    var onOpenPrep: (() -> Void)?
    var isPrepInFront: () -> Bool = { false }
    /// A check-in came due with the app open.
    var onArrival: (() -> Void)?
    /// The coach texted from your Mac.
    var onText: ((MacLink.Text) -> Void)?
    /// What to play, asked each time something is booked. Nothing plays without the notification permission.
    var prefs: () -> Prefs = { Prefs() }
    var messageSound: UNNotificationSound? { prefs().playsMessageSound && !Sound.isQuiet ? Sound.message.notification : nil }
    var timerSound: UNNotificationSound? { prefs().sounds && !Sound.isQuiet ? Sound.timer.notification : nil }

    override init() {
        super.init()
        center.delegate = self
    }

    /// iOS only asks once, so after a no the way back is in its Settings.
    static let refused = "Notifications are off, so check-ins only show up here in the app. You can turn them on in iPhone Settings."
    static var settings: URL { URL(string: UIApplication.openNotificationSettingsURLString)! }

    func connect() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false }

    func isAllowed() async -> Bool {
        let s = await center.notificationSettings().authorizationStatus
        return s == .authorized || s == .provisional
    }

    private var syncing: Task<Void, Never>?

    /// One at a time, or an older run could put back a check-in that was just removed.
    func sync(_ checkIns: [CheckIn]) {
        syncing = Task { [syncing] in
            await syncing?.value
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("checkin-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            // iOS keeps 64 pending notifications per app. Repeats are laid out ahead of time.
            var times: [(CheckIn, Date)] = []
            for c in checkIns where !c.delivered {
                for n in 0..<(c.repeatDays == nil ? 1 : 6) {
                    let at = Calendar.current.date(byAdding: .day, value: n * (c.repeatDays ?? 0), to: c.at)!
                    if at > .now { times.append((c, at)) }
                }
            }
            for (n, (c, at)) in times.sorted(by: { $0.1 < $1.1 }).prefix(50).enumerated() {
                let content = UNMutableNotificationContent()
                content.title = "Coach"
                content.body = c.message
                content.sound = messageSound
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                try? await center.add(UNNotificationRequest(identifier: "checkin-\(n)-\(c.id)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
    }

    #if DEBUG
    func pending() async -> [String] {
        await syncing?.value
        return await center.pendingNotificationRequests().map { r in
            let at = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            return "\(at?.formatted(date: .abbreviated, time: .shortened) ?? "now") \(r.content.title): \(r.content.body)"
        }.sorted()
    }
    #endif

    func post(_ text: String) {
        let c = UNMutableNotificationContent()
        c.title = "Coach"
        c.body = text
        c.sound = messageSound
        center.add(UNNotificationRequest(identifier: "coach-\(newID())", content: c, trigger: nil))
    }

    nonisolated static func text(_ n: UNNotification) -> MacLink.Text? {
        guard let c = n.request.content.userInfo["coach"] as? [String: Any], let id = c["id"] as? String else { return nil }
        return .init(id: id, at: (c["at"] as? String).flatMap(Dates.parse) ?? n.date, text: n.request.content.body)
    }
    /// Texts from your Mac still on the Lock Screen. They're in the chat even if the Mac can't be reached now.
    func arrived() async -> [MacLink.Text] { await center.deliveredNotifications().compactMap(Self.text).sorted { $0.at < $1.at } }

    /// Buzzes when a rest or hold ends while the phone is locked.
    func syncTimer(_ s: Session?) {
        center.removePendingNotificationRequests(withIdentifiers: ["timer"])
        guard let t = s?.timer, t.pausedRemaining == nil, let s else { return }
        let left = t.endsAt.timeIntervalSinceNow
        guard left > 1 else { return }
        let c = UNMutableNotificationContent()
        c.title = t.kind == .rest ? "Rest's up" : "Time! Nice hold"
        c.body = (t.kind == .rest ? s.current : s.next).map { "\($0.exercise.name), \($0.set.summary)" } ?? "That's the last one."
        c.sound = timerSound
        c.interruptionLevel = .timeSensitive
        center.add(UNNotificationRequest(identifier: "timer", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }

    /// Each kitchen timer rings by itself, with the app closed too.
    func syncPrep(_ s: PrepSession?) {
        let want = s?.running() ?? []
        center.getPendingNotificationRequests { [center] all in
            let gone = all.map(\.identifier).filter { id in id.hasPrefix("prep-") && !want.contains { "prep-\($0.id)" == id } }
            center.removePendingNotificationRequests(withIdentifiers: gone)
        }
        // Once they've seen to a timer, its alert has nothing left to say.
        let open = (s?.timers ?? []).filter { $0.seen != true }.map { "prep-\($0.id)" }
        center.getDeliveredNotifications { [center] all in
            let old = all.map(\.request.identifier).filter { $0.hasPrefix("prep-") && !open.contains($0) }
            if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
        }
        for t in want where t.endsAt.timeIntervalSinceNow > 1 {
            let c = UNMutableNotificationContent()
            c.title = "Time's up: \(t.title)"
            c.body = s?.steps.first { $0.id == t.id }?.check ?? "Have a look at it."
            c.sound = timerSound
            c.interruptionLevel = .timeSensitive
            center.add(UNNotificationRequest(identifier: "prep-\(t.id)", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: t.endsAt.timeIntervalSinceNow, repeats: false)))
        }
    }

    // These take completion handlers on purpose. The async versions finish on a background thread,
    // and UIKit ends the app for that: every tap on a notification crashed it.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        // In the app, the chat and the timer already show it.
        let id = n.request.identifier, text = Self.text(n)
        nonisolated(unsafe) let done = done
        DispatchQueue.main.async {
            if let text { self.onText?(text); return done([]) }
            // A kitchen timer has to be seen on any screen but its own, which rings by itself.
            if id.hasPrefix("prep-") { return done(self.isPrepInFront() ? [] : [.banner, .sound]) }
            if id != "timer" { self.onArrival?() }
            done([])
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let id = r.notification.request.identifier, text = Self.text(r.notification)
        nonisolated(unsafe) let done = done
        DispatchQueue.main.async {
            if let text { self.onText?(text) }
            if id.hasPrefix("prep-") { self.onOpenPrep?() } else if id != "timer" { self.onOpen?() }
            done()
        }
    }
}

final class CalendarService: @unchecked Sendable {
    /// Slow to make, so it waits until the calendar is really used.
    private lazy var events = EKEventStore()

    func connect() async -> Bool { (try? await events.requestFullAccessToEvents()) ?? false }

    #if DEBUG
    /// A made-up event tomorrow at 9, for trying the calendar in the simulator. `clear` takes it away again.
    func seed(clear: Bool) throws {
        let day = Day.today.adding(1).start
        for e in events.events(matching: events.predicateForEvents(withStart: day, end: day.addingTimeInterval(86400), calendars: nil)) where e.title == "Made-up dentist" { try events.remove(e, span: .thisEvent) }
        guard !clear else { return }
        let e = EKEvent(eventStore: events)
        e.title = "Made-up dentist"; e.startDate = day.addingTimeInterval(6 * 3600); e.endDate = day.addingTimeInterval(7 * 3600); e.calendar = events.defaultCalendarForNewEvents
        try events.save(e, span: .thisEvent)
    }
    #endif

    static func local(_ d: Date, _ dayOnly: Bool, zone: TimeZone = .current) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: zone, from: d)
        let day = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        return dayOnly ? day : day + String(format: "T%02d:%02d", c.hour!, c.minute!)
    }

    func busy(days: Int) throws -> JSON {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw StoreError("The calendar isn't connected. Offer the connect_calendar card.") }
        let p = events.predicateForEvents(withStart: .now, end: .now.addingTimeInterval(Double(days) * 86400), calendars: nil)
        return .array(events.events(matching: p).filter { $0.availability != .free }.prefix(150).map { e in
            // In the phone's own time, like every other time the coach sees.
            ["title": .string(e.title ?? "Busy"), "start": .string(Self.local(e.startDate, e.isAllDay)), "end": .string(Self.local(e.endDate, e.isAllDay)), "all_day": .bool(e.isAllDay)]
        })
    }
}
