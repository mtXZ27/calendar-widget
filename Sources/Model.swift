import SwiftUI
import EventKit

enum Appearance: String, CaseIterable {
    case system = "Automatic", light = "Light", dark = "Dark"
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum Section { case agenda, notes, reminders }

enum Mode { case days, months, years }

struct AgendaItem: Identifiable, Equatable {
    enum Kind { case event, reminder }
    let id: String
    let kind: Kind
    let title: String
    let time: String?
    let color: Color
    var done = false
    var link: URL? = nil
    var allDay = false
    var start: Date? = nil
    var end: Date? = nil
    var due: Date? = nil
    var hasTime = false

    func overdue(at now: Date) -> Bool {
        guard let due, !done else { return false }
        return hasTime ? due < now : due < Calendar.current.startOfDay(for: now)
    }
}

@MainActor
final class CalendarModel: ObservableObject {
    @Published var month: Date          // first day of the visible month
    @Published var selected: Date
    @Published var today: Date
    @Published var mode: Mode = .days
    @Published var section: Section?        // at most one accordion is open
    var expanded: Bool { get { section == .agenda } set { section = newValue ? .agenda : nil } }
    private var sectionBeforeQuiet: Section?

    @Published var showAllDay = !UserDefaults.standard.bool(forKey: "hideAllDay") { didSet { keep(!showAllDay, "hideAllDay"); reload() } }
    @Published var showNotes = !UserDefaults.standard.bool(forKey: "hideNotes") {
        didSet { keep(!showNotes, "hideNotes"); if !showNotes, section == .notes { section = nil } }
    }
    /// Hides events, reminders and notes; the plain calendar stays.
    @Published var quiet = UserDefaults.standard.bool(forKey: "quiet") {
        didSet {
            guard quiet != oldValue else { return }
            keep(quiet, "quiet")
            if quiet { sectionBeforeQuiet = section; section = nil } else { section = sectionBeforeQuiet; reload() }
        }
    }

    @Published var notes: [NoteItem] = []
    @Published var notesState = NotesState.idle
    @Published var composing: Section?
    @Published var drafts: [Section: String] = [:]
    @Published var reminders: [AgendaItem] = []
    @Published var ahead: [NextEvent] = []      // today's timed events that have not ended
    @Published var now = Clock.now()
    @Published var forecast: Forecast?
    @Published var locationDenied = false
    @Published var showWeather = UserDefaults.standard.bool(forKey: "weather") {
        didSet { keep(showWeather, "weather"); if showWeather { startWeather(force: true) } else { forecast = nil } }
    }
    private lazy var weather: WeatherService = {
        let w = WeatherService()
        w.onUpdate = { [weak self] f in guard let self, self.showWeather else { return }; self.locationDenied = false; self.forecast = f }
        w.onDenied = { [weak self] in self?.locationDenied = true }
        return w
    }()
    @Published var peeked: Date?            // the date under a resting pointer
    private var peekTask: Task<Void, Never>?
    var dragging: String?                   // the reminder being dragged
    @Published var saving = false
    @Published var saveFailed = false
    var openedNote: String?             // demo only
    var makeKey: () -> Void = {}

    private func keep(_ v: Bool, _ key: String) { if !demo { UserDefaults.standard.set(v, forKey: key) } }

    /// calendar-widget://quiet/on, /off or /toggle, meant for a Shortcuts automation.
    func handle(_ url: URL) {
        guard url.scheme == "calendar-widget", url.host == "quiet" else { return }
        withAnimation(.smooth(duration: 0.45)) {
            switch url.lastPathComponent {
            case "on": quiet = true
            case "off": quiet = false
            case "toggle": quiet.toggle()
            default: break
            }
        }
    }

    @Published var direction = 1
    @Published var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet { if !demo { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") } }
    }
    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    @Published var dots: [Date: [Color]] = [:]
    @Published var items: [AgendaItem] = []
    @Published var eventsAllowed = true
    @Published var remindersAllowed = true
    var foldOverride: CGFloat?          // only used by --selftest

    let cal: Calendar
    let demo: Bool
    private let store = EKEventStore()
    private var finishing: [String: EKReminder] = [:]   // ticked off, still briefly visible
    private var reminderRequest = 0

    init(demo: Bool = false) {
        self.demo = demo
        cal = Calendar.autoupdatingCurrent
        let now = cal.startOfDay(for: Clock.now())
        today = now
        selected = now
        month = cal.dateInterval(of: .month, for: now)!.start
    }

    // MARK: Dates

    var year: Int { cal.component(.year, from: month) }
    var monthIndex: Int { cal.component(.month, from: month) - 1 }
    var isHome: Bool { mode == .days && cal.isDate(month, equalTo: today, toGranularity: .month) && selected == today }
    var firstYearOnPage: Int { year - year % 12 }

    var gridDays: [Date] {
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        return (0..<42).map { cal.date(byAdding: .day, value: $0 - lead, to: month)! }
    }

    var weekdaySymbols: [String] {
        let s = cal.veryShortStandaloneWeekdaySymbols, f = cal.firstWeekday - 1
        return Array(s[f...] + s[..<f])
    }

    // MARK: Navigation

    func step(_ n: Int) {
        direction = n
        switch mode {
        case .days: month = cal.date(byAdding: .month, value: n, to: month)!
        case .months: month = cal.date(byAdding: .year, value: n, to: month)!
        case .years: month = cal.date(byAdding: .year, value: 12 * n, to: month)!
        }
        loadDots()
    }

    func show(year y: Int? = nil, month m: Int? = nil) {
        month = cal.date(from: DateComponents(year: y ?? year, month: m ?? monthIndex + 1, day: 1))!
        loadDots()
    }

    func select(_ day: Date) {
        selected = day
        if !cal.isDate(day, equalTo: month, toGranularity: .month) {
            direction = day < month ? -1 : 1
            month = cal.dateInterval(of: .month, for: day)!.start
            loadDots()
        }
        loadAgenda()
    }

    func goToday() {
        direction = today < month ? -1 : 1
        mode = .days
        selected = today
        month = cal.dateInterval(of: .month, for: today)!.start
        reload()
    }

    func dayChanged() {
        let now = cal.startOfDay(for: Clock.now())
        guard now != today else { return reload() }
        let wasHome = isHome
        let followed = selected == today
        today = now
        if followed { selected = now }
        if wasHome { month = cal.dateInterval(of: .month, for: now)!.start }
        reload()
    }

    // MARK: Data

    func start() async {
        if !demo {
            eventsAllowed = (try? await store.requestFullAccessToEvents()) ?? false
            remindersAllowed = (try? await store.requestFullAccessToReminders()) ?? false
        }
        reload()
    }

    func reload() {
        if !demo {
            eventsAllowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
            remindersAllowed = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        }
        loadDots()
        loadAgenda()
        loadAhead()
        loadReminders()
    }

    private func loadDots() {
        if demo { dots = Demo.dots(for: gridDays, cal: cal); return }
        guard eventsAllowed else { dots = [:]; return }
        let days = gridDays
        let end = cal.date(byAdding: .day, value: 1, to: days.last!)!
        var out: [Date: [Color]] = [:]
        for e in store.events(matching: store.predicateForEvents(withStart: days[0], end: end, calendars: nil)) where showAllDay || !e.isAllDay {
            let color = Color(nsColor: e.calendar.color)
            var d = cal.startOfDay(for: max(e.startDate, days[0]))
            repeat {
                if out[d, default: []].count < 3, !out[d, default: []].contains(color) { out[d, default: []].append(color) }
                d = cal.date(byAdding: .day, value: 1, to: d)!
            } while d < min(e.endDate, end)
        }
        dots = out
    }

    private func loadAgenda() {
        items = demo ? (selected == today ? Demo.items.filter { showAllDay || !$0.allDay } : []) : events(on: selected)
    }

    private func events(on start: Date) -> [AgendaItem] {
        guard eventsAllowed else { return [] }
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
                .filter { showAllDay || !$0.isAllDay }
                .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
                .map { e in
                    AgendaItem(id: "e\(e.eventIdentifier ?? "")\(e.startDate.timeIntervalSince1970)", kind: .event,
                               title: e.title ?? "Untitled",
                               time: e.isAllDay ? "All day" : e.startDate.formatted(date: .omitted, time: .shortened),
                               color: Color(nsColor: e.calendar.color), link: Self.link(to: e),
                               allDay: e.isAllDay, start: e.startDate, end: e.endDate)
                }
    }

    /// Everything still open: overdue first, then by date, then undated.
    func loadReminders() {
        if demo { if reminders.isEmpty { reminders = Demo.reminders(today: today) }; return }
        guard remindersAllowed else { reminders = []; return }
        reminderRequest += 1
        let request = reminderRequest
        store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { found in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard request == self.reminderRequest else { return }
                    var all = found ?? []
                    let ids = Set(all.map(\.calendarItemIdentifier))
                    all += self.finishing.filter { !ids.contains($0.key) }.values
                    let list = all.map { r in
                        AgendaItem(id: "r" + r.calendarItemIdentifier, kind: .reminder, title: r.title ?? "Untitled", time: nil,
                                   color: Color(nsColor: r.calendar.color), done: r.isCompleted,
                                   due: r.dueDateComponents.flatMap { self.cal.date(from: $0) }, hasTime: r.dueDateComponents?.hour != nil)
                    }.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
                    withAnimation(.smooth(duration: 0.35)) { self.reminders = Array(list.prefix(60)) }
                }
            }
        }
    }

    var overdueCount: Int { reminders.filter { $0.overdue(at: now) }.count }

    // MARK: Next up

    var next: NextEvent? { ahead.first { $0.end > now } }

    func tick() {
        let t = Clock.now()
        if !cal.isDate(t, equalTo: now, toGranularity: .minute) { now = t }
        startWeather()
    }

    private func loadAhead() {
        now = Clock.now()
        if demo { ahead = [NextEvent(title: "Design review", start: now.addingTimeInterval(25 * 60 - 1), end: now.addingTimeInterval(85 * 60), join: URL(string: "https://meet.google.com/abc-defg-hij"))]; return }
        guard eventsAllowed else { ahead = []; return }
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        ahead = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { e in !e.isAllDay && e.status != .canceled && !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined } }
            .sorted { $0.startDate < $1.startDate }
            .map { NextEvent(title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate, join: Self.meeting(in: [$0.url?.absoluteString, $0.location, $0.notes])) }
    }

    /// Finds a video call link. Only https links on known services count, since anyone can send an invitation.
    static func meeting(in texts: [String?]) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com", "meet.jit.si"]
        let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for text in texts.compactMap({ $0 }) {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let u = m.url, u.scheme?.lowercased() == "https", let h = u.host?.lowercased(), u.path.count > 1,
                      hosts.contains(where: { h == $0 || h.hasSuffix("." + $0) }) else { continue }
                if h.hasSuffix("zoom.us"), u.path.range(of: #"^/(j|my|s|w|wc)/"#, options: .regularExpression) == nil { continue }
                return u
            }
        }
        return nil
    }

    // MARK: Weather

    func startWeather(force: Bool = false) { if showWeather, !demo { weather.refresh(force: force) } }

    func openWeather() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") { _ = openURL(app) } else { NSSound.beep() }
    }

    var sun: (rise: Double, set: Double) { forecast?.days[today].map { ($0.sunrise, $0.sunset) } ?? (6.75, 18.75) }

    // MARK: Timeline and peeking

    var plan: DayPlan? { DayPlan(items: items, day: selected, now: now, cal: cal) }
    /// Rows shown above the timeline: all-day events.
    var listed: [AgendaItem] { plan == nil ? items : items.filter { $0.allDay || $0.start == nil } }

    func hover(_ day: Date, _ inside: Bool) {
        peekTask?.cancel()
        if !inside { if peeked == day { peeked = nil }; return }
        peekTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled, !quiet, mode == .days { peeked = day }
        }
    }

    func peek(_ day: Date) -> [AgendaItem] {
        let due = reminders.filter { r in !r.done && r.due.map { cal.isDate($0, inSameDayAs: day) } ?? false }
        return (demo ? (day == today ? Demo.items.filter { showAllDay || !$0.allDay } : []) : events(on: day)) + due
    }

    // MARK: Rescheduling

    /// Moves a reminder to another day, keeping its time of day and shifting its alerts with it.
    @discardableResult
    func reschedule(_ id: String, to day: Date) -> Bool {
        guard let i = reminders.firstIndex(where: { $0.id == id }) else { return false }
        let item = reminders[i]
        var target = day
        if item.hasTime, let d = item.due {
            let c = cal.dateComponents([.hour, .minute], from: d)
            target = cal.date(bySettingHour: c.hour!, minute: c.minute!, second: 0, of: day) ?? day
        }
        if target == item.due { return true }
        if demo { reminders[i].due = target; return true }
        guard let r = store.calendarItem(withIdentifier: String(id.dropFirst())) as? EKReminder else { return false }
        let old = item.due
        var parts = cal.dateComponents(item.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: target)
        parts.timeZone = r.dueDateComponents?.timeZone == nil ? nil : cal.timeZone
        r.dueDateComponents = parts
        if let old {
            for a in r.alarms ?? [] {
                if let at = a.absoluteDate { a.absoluteDate = at.addingTimeInterval(target.timeIntervalSince(old)) }
            }
        }
        do { try store.save(r, commit: true) } catch { NSLog("Reschedule: %@", "\(error)"); store.reset(); NSSound.beep(); loadReminders(); return false }
        loadReminders()
        return true
    }

    // MARK: Quick add

    func parsed(_ s: Section) -> QuickAdd { QuickAdd.parse(drafts[s] ?? "", base: s == .agenda ? selected : today, now: Clock.now()) }

    func compose(_ s: Section) {
        section = s
        composing = s
        saveFailed = false
        makeKey()
        if s == .notes { loadNotes() }
    }

    func save(_ s: Section) {
        if s == .notes { return saveNote() }
        let q = parsed(s)
        guard !q.title.isEmpty else { return }
        saveFailed = false
        do {
            if s == .agenda { try addEvent(q) } else { try addReminder(q) }
            drafts[s] = ""
            composing = nil
        } catch { NSLog("Quick add: %@", "\(error)"); saveFailed = true }
    }

    private func addEvent(_ q: QuickAdd) throws {
        let start = q.date ?? selected
        if demo { items.append(AgendaItem(id: UUID().uuidString, kind: .event, title: q.title, time: q.hasTime ? start.formatted(date: .omitted, time: .shortened) : "All day", color: Demo.blue, allDay: !q.hasTime, start: start, end: start.addingTimeInterval(q.duration))); return }
        guard let calendar = store.defaultCalendarForNewEvents else { throw CocoaError(.featureUnsupported) }
        let e = EKEvent(eventStore: store)
        e.title = q.title
        e.calendar = calendar
        e.isAllDay = !q.hasTime
        e.startDate = start
        e.endDate = q.hasTime ? start.addingTimeInterval(q.duration) : start
        try store.save(e, span: .thisEvent, commit: true)
        select(cal.startOfDay(for: start))      // show where it landed
        reload()
    }

    private func addReminder(_ q: QuickAdd) throws {
        if demo { reminders.append(AgendaItem(id: UUID().uuidString, kind: .reminder, title: q.title, time: nil, color: Demo.green, due: q.date, hasTime: q.hasTime)); return }
        guard let list = store.defaultCalendarForNewReminders() else { throw CocoaError(.featureUnsupported) }
        let r = EKReminder(eventStore: store)
        r.title = q.title
        r.calendar = list
        if let d = q.date {
            r.dueDateComponents = cal.dateComponents(q.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: d)
            if q.hasTime { r.addAlarm(EKAlarm(absoluteDate: d)) }
        }
        try store.save(r, commit: true)
        loadReminders()
    }

    /// Calendar's own link format. Repeating events also need the date of the occurrence.
    private static func link(to e: EKEvent) -> URL? {
        var path = ""
        if e.hasRecurrenceRules, let date = e.occurrenceDate ?? e.startDate {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = e.isAllDay ? .current : TimeZone(identifier: "UTC")
            f.dateFormat = e.isAllDay ? "yyyyMMdd'T'HHmmss" : "yyyyMMdd'T'HHmmss'Z'"
            path = f.string(from: date) + "/"
        }
        let id = e.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? ""
        return URL(string: "ical://ekevent/\(path)\(id)?method=show&options=more")
    }

    func open(_ item: AgendaItem) {
        if let link = item.link, openURL(link) { return }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { _ = openURL(app) }
    }

    /// Ticks a reminder. It stays visible, struck through, for a moment so a mis-click can be undone.
    func toggle(_ item: AgendaItem) {
        guard item.kind == .reminder, let i = reminders.firstIndex(where: { $0.id == item.id }) else { return }
        if demo { reminders[i].done.toggle(); return }
        let key = String(item.id.dropFirst())
        guard let r = finishing[key] ?? store.calendarItem(withIdentifier: key) as? EKReminder else { return }
        let previous = r.isCompleted
        r.isCompleted.toggle()
        do { try store.save(r, commit: true) } catch {
            r.isCompleted = previous
            NSSound.beep()
            return
        }
        reminders[i].done = r.isCompleted
        if r.isCompleted {
            finishing[key] = r
            Task {
                try? await Task.sleep(for: .seconds(3))
                if finishing[key]?.isCompleted == true { finishing[key] = nil; loadReminders() }
            }
        } else {
            finishing[key] = nil
        }
    }
}

struct NextEvent: Equatable {
    let title: String, start: Date, end: Date, join: URL?
}

enum Demo {
    static let blue = Color(red: 0.30, green: 0.52, blue: 0.86), rose = Color(red: 0.88, green: 0.42, blue: 0.50),
               green = Color(red: 0.36, green: 0.68, blue: 0.50)
    static func at(_ h: Double) -> Date { Calendar.current.startOfDay(for: Clock.now()).addingTimeInterval(h * 3600) }
    static let items = [
        AgendaItem(id: "1", kind: .event, title: "Coffee with Anna", time: "10:30", color: blue, link: URL(string: "ical://ekevent/demo?method=show&options=more"), start: at(10.5), end: at(11.25)),
        AgendaItem(id: "2", kind: .event, title: "Design review", time: "14:00", color: green, link: URL(string: "ical://ekevent/demo2?method=show&options=more"), start: at(14), end: at(15)),
        AgendaItem(id: "5", kind: .event, title: "Tom's birthday", time: "All day", color: rose, allDay: true),
    ]
    static func reminders(today: Date) -> [AgendaItem] {
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: today)! }
        return [
            AgendaItem(id: "3", kind: .reminder, title: "Pick up the dry cleaning", time: nil, color: rose, due: day(-2)),
            AgendaItem(id: "4", kind: .reminder, title: "Send the signed form", time: nil, color: green, due: today),
            AgendaItem(id: "6", kind: .reminder, title: "Book train tickets", time: nil, color: blue, due: day(3)),
            AgendaItem(id: "7", kind: .reminder, title: "Learn to make focaccia", time: nil, color: green),
        ]
    }
    static let notes = ["Gift ideas", "Packing list for the weekend", "Book recommendations", "Kitchen measurements"].enumerated().map {
        NoteItem(id: "n\($0)", title: $1, modified: Clock.now().addingTimeInterval(-Double($0 * 90_000 + 600)))
    }
    static func dots(for days: [Date], cal: Calendar) -> [Date: [Color]] {
        var out: [Date: [Color]] = [:]
        for d in days {
            switch cal.component(.day, from: d) {
            case 3, 17: out[d] = [blue]
            case 9: out[d] = [rose, blue]
            case 12, 24, 27: out[d] = [green]
            case 14: out[d] = [blue, green, rose]
            case 19: out[d] = [rose]
            case 21, 31: out[d] = [blue, rose, green]
            default: break
            }
        }
        return out
    }
}
