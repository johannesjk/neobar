import AppKit
import EventKit
import Shared

/// Tells which appointment is about to start. The calendar reports its own changes, and one timer waits for
/// the next moment that matters, so nothing is polled.
@MainActor public final class AgendaMonitor {
    public var onNext: ((Appointment?) -> Void)?

    nonisolated public static let lead: TimeInterval = 30 * 60
    /// Stays a little after the start, for those who are late.
    nonisolated public static let grace: TimeInterval = 5 * 60
    nonisolated private static let horizon: TimeInterval = 24 * 3600

    private var store: EKEventStore?
    private var timer: Timer?
    private var settling: Timer?
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
    private var sent: Appointment?

    /// Stands in for the calendar in tests.
    private let source: ((Date) -> [Appointment])?

    public convenience init() { self.init(source: nil) }
    init(source: ((Date) -> [Appointment])?) { self.source = source }

    public static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    public static var isUndecided: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }

    /// macOS asks the user the first time.
    public func requestAccess() async -> Bool {
        (try? await EKEventStore().requestFullAccessToEvents()) ?? false
    }

    /// Without permission this does nothing and asks nothing.
    public func start() {
        guard store == nil, source != nil || Self.isAllowed else { return }
        let store = EKEventStore()
        self.store = store
        listen(.default, .EKEventStoreChanged, store)
        listen(.default, .NSSystemClockDidChange, nil)
        listen(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, nil)
        read()
    }

    public func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
        timer?.invalidate()
        settling?.invalidate()
        timer = nil
        settling = nil
        store = nil
        send(nil)
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ object: Any?) {
        tokens.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readSoon() }
        }))
    }

    /// A sync reports many changes in a row; one look afterwards is enough.
    private func readSoon() {
        settling?.invalidate()
        settling = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        settling?.tolerance = 1
    }

    private func read() {
        guard let store else { return }
        let now = Date()
        let all = source?(now) ?? events(in: store, now: now)
        let plan = Self.plan(all, now: now)
        send(plan.show)
        timer?.invalidate()
        let timer = Timer(fire: plan.lookAgain, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func events(in store: EKEventStore, now: Date) -> [Appointment] {
        let search = store.predicateForEvents(withStart: now - Self.grace, end: now + Self.horizon, calendars: nil)
        return store.events(matching: search).filter { event in
            !event.isAllDay && event.status != .canceled
                && event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
        }.map { Appointment(title: $0.title ?? "", start: $0.startDate, link: Self.link($0)) }
    }

    /// What to show now, and when that may change. A new appointment replaces one that has begun.
    nonisolated static func plan(_ all: [Appointment], now: Date) -> (show: Appointment?, lookAgain: Date) {
        let coming = all.filter { $0.start > now }.min { $0.start < $1.start }
        let begun = all.filter { $0.start <= now && now < $0.start + grace }.max { $0.start < $1.start }
        let isNear = coming.map { $0.start - lead <= now } ?? false
        let show = isNear && (begun == nil || coming!.start - grace <= now) ? coming : begun
        var moments = [now + horizon / 2]
        if let begun { moments.append(begun.start + grace) }
        if let coming { moments += [coming.start - lead, coming.start - grace, coming.start] }
        return (show, moments.filter { $0 > now }.min()!)
    }

    private func send(_ new: Appointment?) {
        guard new != sent else { return }
        sent = new
        onNext?(new)
    }

    /// The address Apple's calendar uses for its own events.
    private static func link(_ event: EKEvent) -> URL? {
        var parts = URLComponents()
        parts.scheme = "ical"
        parts.host = "ekevent"
        let day = event.hasRecurrenceRules ? event.startDate.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted)) + "/" : ""
        parts.path = "/" + day + event.calendarItemIdentifier
        parts.queryItems = [URLQueryItem(name: "method", value: "show"), URLQueryItem(name: "options", value: "more")]
        return parts.url
    }
}
