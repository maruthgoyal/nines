import EventKit
import Foundation
import os
import UIKit
import UserNotifications

/// The part of iOS that keeps the alerts. Tests put in one that answers late.
@MainActor
protocol AlertCenter: AnyObject {
    func pending() async -> [String]
    func delivered() async -> [String]
    func add(_ r: UNNotificationRequest) async throws
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
}

private final class PhoneAlerts: AlertCenter {
    private let center = UNUserNotificationCenter.current()
    func pending() async -> [String] { await center.pendingNotificationRequests().map(\.identifier) }
    func delivered() async -> [String] { await center.deliveredNotifications().map(\.request.identifier) }
    func add(_ r: UNNotificationRequest) async throws { try await center.add(r) }
    func removePending(_ ids: [String]) { center.removePendingNotificationRequests(withIdentifiers: ids) }
    func removeDelivered(_ ids: [String]) { center.removeDeliveredNotifications(withIdentifiers: ids) }
}

/// The coach's check-ins and workout timers as local notifications, and what happens when any notification is tapped.
@MainActor
final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var onOpen: (() -> Void)?
    /// A kitchen timer was tapped.
    var onOpenPrep: (() -> Void)?
    var isPrepInFront: () -> Bool = { false }
    /// A check-in came due with the app open.
    var onArrival: (() -> Void)?
    /// The coach texted while the app was closed.
    var onText: ((Away.Text) -> Void)?
    /// What to play, asked each time something is booked. Nothing plays without the notification permission.
    var prefs: () -> Prefs = { Prefs() }
    var messageSound: UNNotificationSound? { prefs().playsMessageSound && !Sound.isQuiet ? Sound.message.notification : nil }
    var timerSound: UNNotificationSound? { prefs().sounds && !Sound.isQuiet ? Sound.timer.notification : nil }

    private let alerts: AlertCenter
    init(alerts: AlertCenter? = nil) {
        self.alerts = alerts ?? PhoneAlerts()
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

    // MARK: Booking

    /// Each kind of alert is brought in line one run at a time. iOS answers late, and an older run that finished after a newer one
    /// took away the alert of a timer that had just started.
    private enum Kind { case checkIns, timer, prep, text }
    private var runs: [Kind: (n: Int, task: Task<Void, Never>)] = [:]

    private func inOrder(_ kind: Kind, _ work: @escaping @MainActor () async -> Void) {
        let before = runs[kind], n = (before?.n ?? 0) + 1
        runs[kind] = (n, Task {
            await before?.task.value
            // Something newer is waiting, and that's how it should end up.
            guard kind == .text || runs[kind]?.n == n else { return }
            await work()
        })
    }

    /// Everything is with iOS. The app can be put to sleep right after a button on the Lock Screen, so those wait for this.
    func settle() async {
        for kind in [Kind.checkIns, .timer, .prep, .text] {
            while let r = runs[kind] { await r.task.value; if runs[kind]?.n == r.n { break } }
        }
    }

    private func book(_ id: String, _ content: UNNotificationContent, _ trigger: UNNotificationTrigger?) async {
        do { try await alerts.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) }
        catch {
            #if DEBUG
            Logger(subsystem: "alerts", category: "booking").error("\(id, privacy: .public) wasn't booked: \(error, privacy: .public)")
            #endif
        }
    }
    private func book(_ id: String, _ content: UNNotificationContent, in seconds: TimeInterval) async {
        await book(id, content, UNTimeIntervalNotificationTrigger(timeInterval: max(0.5, seconds), repeats: false))
    }

    func sync(_ checkIns: [CheckIn]) {
        inOrder(.checkIns) { [self] in
            // iOS keeps 64 pending notifications per app. Repeats are laid out ahead of time.
            var times: [(CheckIn, Int, Date)] = []
            for c in checkIns where !c.delivered {
                for n in 0..<(c.repeatDays == nil ? 1 : 6) {
                    let at = Calendar.current.date(byAdding: .day, value: n * (c.repeatDays ?? 0), to: c.at)!
                    if at > .now { times.append((c, n, at)) }
                }
            }
            let want = times.sorted(by: { $0.2 < $1.2 }).prefix(50).map { (id: "checkin-\($0.0.id)-\($0.1)", text: $0.0.message, at: $0.2) }
            // Only what's no longer wanted goes. Taking them all out first would lose the rest if the app closed halfway.
            let ids = Set(want.map(\.id)), gone = await alerts.pending().filter { $0.hasPrefix("checkin-") && !ids.contains($0) }
            if !gone.isEmpty { alerts.removePending(gone) }
            for w in want {
                let content = UNMutableNotificationContent()
                content.title = "Coach"
                content.body = w.text
                content.sound = messageSound
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: w.at)
                await book(w.id, content, UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            }
        }
    }

    #if DEBUG
    func pending() async -> [String] {
        await settle()
        return await center.pendingNotificationRequests().map { r in
            let at = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            return "\(at?.formatted(date: .abbreviated, time: .shortened) ?? "now") \(r.content.title): \(r.content.body)"
        }.sorted()
    }
    #endif

    func post(_ text: String) {
        inOrder(.text) { [self] in
            let c = UNMutableNotificationContent()
            c.title = "Coach"
            c.body = text
            c.sound = messageSound
            await book("coach-\(newID())", c, nil)
        }
    }

    nonisolated static func text(_ n: UNNotification) -> Away.Text? {
        guard let c = n.request.content.userInfo["coach"] as? [String: Any], let id = c["id"] as? String else { return nil }
        return .init(id: id, at: (c["at"] as? String).flatMap(Dates.parse) ?? n.date, text: n.request.content.body)
    }
    /// The coach's texts still on the Lock Screen. They're in the chat even if the server can't be reached now.
    func arrived() async -> [Away.Text] { await center.deliveredNotifications().compactMap(Self.text).sorted { $0.at < $1.at } }

    /// Whoever signs in next mustn't get the last one's texts in their chat.
    func clear() { center.removeAllDeliveredNotifications() }

    /// Whether an alert on the Lock Screen is about the timer they're still on: it has run out, and they haven't moved on.
    /// Up to a second early counts too, since iOS rings by its own clock.
    static func keepsAlert(_ s: Session?, now: Date = .now) -> Bool {
        guard let t = s?.timer, t.kind != .count, t.pausedRemaining == nil else { return false }
        return t.endsAt.timeIntervalSince(now) <= 1
    }

    /// Buzzes when a rest or hold ends while the phone is locked.
    func syncTimer(_ s: Session?) {
        inOrder(.timer) { [self] in
            // One that rang for a rest or a hold that's behind them has nothing left to say.
            if !Self.keepsAlert(s) { alerts.removeDelivered(["timer"]) }
            guard let s, let t = s.timer, t.kind != .count, t.pausedRemaining == nil, t.endsAt.timeIntervalSinceNow > 1 else { return alerts.removePending(["timer"]) }
            let c = UNMutableNotificationContent()
            c.title = t.kind == .rest ? "Rest's up" : "Time! Nice hold"
            c.body = (t.kind == .rest ? s.current : s.next).map { "\($0.exercise.name.label()), \($0.set.summary)" } ?? "That's the last one."
            c.sound = timerSound
            c.interruptionLevel = .timeSensitive
            // Takes the place of the one before it.
            await book("timer", c, in: t.endsAt.timeIntervalSinceNow)
        }
    }

    /// Each kitchen timer rings by itself, with the app closed too.
    func syncPrep(_ s: PrepSession?) {
        inOrder(.prep) { [self] in
            let want = s?.running() ?? []
            // New ones first, before waiting for any answer: the app may be closed the moment after.
            for t in want where t.endsAt.timeIntervalSinceNow > 1 {
                let c = UNMutableNotificationContent()
                c.title = "Time's up: \(t.title.label())"
                c.body = s?.steps.first { $0.id == t.id }?.check ?? "Have a look at it."
                c.sound = timerSound
                c.interruptionLevel = .timeSensitive
                // iOS stacks alerts of one kind and shows only the last. The chicken mustn't end up under the chili.
                c.threadIdentifier = "prep-\(t.id)"
                await book("prep-\(t.id)", c, in: t.endsAt.timeIntervalSinceNow)
            }
            let running = Set(want.map { "prep-\($0.id)" }), gone = await alerts.pending().filter { $0.hasPrefix("prep-") && !running.contains($0) }
            if !gone.isEmpty { alerts.removePending(gone) }
            // Once they've seen to a timer, its alert has nothing left to say.
            let open = Set((s?.timers ?? []).filter { $0.seen != true }.map { "prep-\($0.id)" }), old = await alerts.delivered().filter { $0.hasPrefix("prep-") && !open.contains($0) }
            if !old.isEmpty { alerts.removeDelivered(old) }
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
