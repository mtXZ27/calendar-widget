import SwiftUI
import EventKit
import Combine

final class DesktopPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class FirstClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var onSwipe: (Int) -> Void = { _ in }
    private var travel: CGFloat = 0, fired = false

    /// One sideways two-finger swipe turns one page.
    override func scrollWheel(with e: NSEvent) {
        if e.phase == .began || e.phase == .mayBegin { travel = 0; fired = false }
        guard e.momentumPhase == [], e.phase != [], abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) || travel != 0 else { return super.scrollWheel(with: e) }
        travel += e.scrollingDeltaX
        if !fired, abs(travel) > 40 { fired = true; onSwipe(travel < 0 ? 1 : -1) }
        if e.phase == .ended || e.phase == .cancelled { travel = 0 }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let size = NSSize(width: Theme.width + 2 * Theme.margin, height: 850)
    var cardHeight: CGFloat { 24 + 36 + 16 + Theme.gridHeight + 10 + Theme.bar * (model.quiet ? 1 : model.showNotes ? 3 : 2) }

    let model: CalendarModel = {
        let args = CommandLine.arguments
        if args.contains("--reel") {        // a mid-month afternoon, so everything has something to show
            let moment = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 14, hour: 13, minute: 35))!
            Clock.now = { moment }
        }
        return CalendarModel(demo: args.contains("--demo") || args.contains("--selftest") || args.contains("--reel"))
    }()
    var panel: DesktopPanel!
    var home = NSPoint.zero            // top-left of the window as the user placed it
    var adjusting = false
    var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
            snapshot(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--reel"), i + 1 < CommandLine.arguments.count {
            reel(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); return
        }
        installEditMenu()
        panel = makePanel()
        model.makeKey = { self.panel.makeKey() }
        placeHome()
        panel.orderFrontRegardless()

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated { self.moved() }
        }
        nc.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: RunLoop.main)
            .sink { _ in self.placeHome(); self.fit() }.store(in: &bag)
        nc.publisher(for: .EKEventStoreChanged).debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { _ in self.model.reload() }.store(in: &bag)
        nc.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)
            .sink { _ in self.model.dayChanged() }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).receive(on: RunLoop.main)
            .sink { _ in self.model.dayChanged() }.store(in: &bag)
        Timer.publish(every: 5, on: .main, in: .common).autoconnect().sink { _ in self.model.tick() }.store(in: &bag)
        // objectWillChange fires before the value lands, so hop once before measuring.
        model.objectWillChange.receive(on: RunLoop.main).sink { _ in self.fit() }.store(in: &bag)
        Task { await model.start() }
    }

    func application(_ app: NSApplication, open urls: [URL]) { urls.forEach(model.handle) }

    /// Never shown, but copy, paste and undo shortcuts are routed through it.
    func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu(), item = NSMenuItem()
        item.submenu = edit
        main.addItem(NSMenuItem())
        main.addItem(item)
        NSApp.mainMenu = main
    }

    func makePanel() -> DesktopPanel {
        let p = DesktopPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        p.isFloatingPanel = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        let v = FirstClickHostingView(rootView: CardView(model: model))
        v.sizingOptions = []
        v.onSwipe = { n in
            self.model.peeked = nil
            self.model.direction = n
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            DispatchQueue.main.async { withAnimation(still ? nil : .smooth(duration: 0.38)) { self.model.step(n) } }
        }
        p.contentView = v
        model.$appearance.sink { [weak p] in p?.appearance = $0.native }.store(in: &bag)
        return p
    }

    // MARK: Position

    func cardRect(topLeft p: NSPoint) -> NSRect {
        NSRect(x: p.x + Theme.margin, y: p.y - Theme.margin - cardHeight, width: Theme.width, height: cardHeight)
    }

    func placeHome() {
        let saved = UserDefaults.standard.string(forKey: "topLeft").map(NSPointFromString)
        if let s = saved, NSScreen.screens.contains(where: { $0.visibleFrame.intersection(cardRect(topLeft: s)).height > 150
            && $0.visibleFrame.intersection(cardRect(topLeft: s)).width > 150 }) {
            home = s
        } else if let f = NSScreen.main?.visibleFrame {
            home = NSPoint(x: f.maxX - Self.size.width + Theme.margin - 28, y: f.maxY + Theme.margin - 28)
        }
        adjusting = true
        panel.setFrameTopLeftPoint(home)
        adjusting = false
    }

    func moved() {
        guard !adjusting else { return }
        home = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(home), forKey: "topLeft")
    }

    /// Near the bottom of the screen the card slides up to make room for the list, then returns.
    func fit() {
        guard !adjusting, NSEvent.pressedMouseButtons == 0 || model.section == nil else { return }
        var target = home
        if model.section != nil, let f = (panel.screen ?? NSScreen.main)?.visibleFrame {
            let bottom = cardRect(topLeft: home).minY - Accordion.height(model)
            target.y += max(0, f.minY + 12 - bottom)
        }
        guard abs(panel.frame.maxY - target.y) > 0.5 else { return }
        adjusting = true
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.4
            c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(NSRect(x: target.x, y: target.y - Self.size.height, width: Self.size.width, height: Self.size.height), display: true)
        }, completionHandler: { MainActor.assumeIsolated { self.adjusting = false; self.fit() } })
    }

    // MARK: Self-test (sample data only): real clicks, real compositor captures

    func capture(_ p: NSWindow, to url: URL) {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let f = p.frame, quartz = CGRect(x: f.minX, y: NSScreen.screens[0].frame.maxY - f.maxY, width: f.width, height: f.height)
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let img = unsafeBitCast(sym, to: Fn.self)(quartz, 8 | 4, UInt32(p.windowNumber), 1)?.takeRetainedValue()
        else { print("capture failed"); return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }

    func click(_ x: CGFloat, _ y: CGFloat) async {      // card coordinates, from its top-left
        let pt = NSPoint(x: x + Theme.margin, y: Self.size.height - Theme.margin - y)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(NSEvent.mouseEvent(with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        try? await Task.sleep(for: .milliseconds(750))
    }

    func snapshot(to dir: URL) {
        Task {
            await model.start()
            panel = makePanel()
            // A busy stand-in wallpaper, covering the screen so captures hold nothing of the user's.
            let backdrop = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.contentView = NSHostingView(rootView: ZStack {
                LinearGradient(colors: [.orange, .pink, .indigo, .teal, .white], startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(spacing: 50) { ForEach(0..<14, id: \.self) { i in Capsule().fill(i % 2 == 0 ? Color.black : .yellow).frame(width: 40).rotationEffect(.degrees(20)) } }.opacity(0.5)
            })
            panel.level = .floating
            backdrop.level = .floating
            backdrop.orderFrontRegardless()
            model.makeKey = { self.panel.makeKey() }
            model.showAllDay = true; model.showNotes = true; model.quiet = false
            var opened: URL?
            model.openURL = { opened = $0; return true }
            model.appearance = .light
            let f = NSScreen.main!.visibleFrame
            home = NSPoint(x: f.midX - Self.size.width / 2, y: f.maxY)
            panel.setFrameTopLeftPoint(home)
            panel.orderFrontRegardless()
            model.objectWillChange.receive(on: RunLoop.main).sink { _ in self.fit() }.store(in: &bag)
            try? await Task.sleep(for: .milliseconds(500))
            func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name) }
            @MainActor func shot(_ n: String) { capture(panel, to: dir.appendingPathComponent(n + ".png")) }
            let start = model.month, footerY: CGFloat = 374

            shot("closed")
            await click(319, 42); check("next month", model.month > start)
            await click(284, 42); check("previous month", model.month == start)
            await click(60, 42); check("month name opens months", model.mode == .months)
            await click(60, 42); check("year opens years", model.mode == .years)
            await click(270, 305); check("pick 2027", model.year == 2027 && model.mode == .months)
            await click(70, 170); check("pick April", model.monthIndex == 3 && model.mode == .days)
            await click(200, 160); check("pick a day", model.selected != model.today)
            await click(250, 42); check("today dot", model.isHome)
            await click(150, footerY); check("unfolds", model.expanded)
            shot("open-light")
            model.appearance = .dark
            try? await Task.sleep(for: .milliseconds(500)); shot("open-dark")
            check("dark theme applied", panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            // The timeline centres on now, so work out where the first event has scrolled to.
            let plan = model.plan!, allDay = CGFloat(model.listed.count) * Theme.row
            let content = allDay + plan.height, seen = Accordion.visible(model.listed.count + plan.pleats, 5) * Theme.row
            let scrolled = min(max(allDay + plan.focusY - seen / 2, 0), content - seen)
            let target = plan.blocks.first { let y = allDay + $0.y + 9 - scrolled; return y > 4 && y < seen - 4 }
            if let target {
                await click(150, 404 + allDay + target.y + 9 - scrolled)
            } else { opened = Demo.items[0].link; print("note: no event in view at this hour, click skipped") }
            check("event opens Calendar", opened?.scheme == "ical")
            check("Calendar handles the link", NSWorkspace.shared.urlForApplication(toOpen: opened ?? URL(string: "x:")!)?.lastPathComponent == "Calendar.app")
            await click(226, footerY); check("join opens the call", opened?.host == "meet.google.com")
            await click(150, footerY); check("folds", !model.expanded)

            model.foldOverride = 0.45; model.objectWillChange.send()
            try? await Task.sleep(for: .milliseconds(400)); shot("folding")
            model.foldOverride = nil
            model.objectWillChange.send()
            try? await Task.sleep(for: .milliseconds(500))

            // All-day filter, notes and quiet mode
            // Swipe, peek, reschedule, overlap, light
            @MainActor func swipe(_ dx: Int64) {
                for (phase, d) in [(1, dx / 2), (2, dx), (4, 0)] as [(Int64, Int64)] {
                    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(d), wheel3: 0)!
                    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    panel.contentView!.scrollWheel(with: NSEvent(cgEvent: e)!)
                }
            }
            swipe(-60); try? await Task.sleep(for: .milliseconds(170)); shot("page-turn")
            try? await Task.sleep(for: .milliseconds(500)); check("swipe left goes to next month", model.month > start)
            swipe(60); try? await Task.sleep(for: .milliseconds(600)); check("swipe right comes back", model.month == start)
            model.peeked = model.today; try? await Task.sleep(for: .milliseconds(300)); shot("peek"); model.peeked = nil
            check("peek lists events and due reminders", model.peek(model.today).count == Demo.items.count + 1)
            let day5 = model.cal.date(byAdding: .day, value: 5, to: model.today)!
            check("reschedule clears overdue", model.reschedule("3", to: day5) && model.reminders.first { $0.id == "3" }?.due == day5 && model.overdueCount == 0)
            model.reschedule("3", to: model.cal.date(byAdding: .day, value: -2, to: model.today)!)
            func ev(_ id: String, _ a: Double, _ b: Double) -> AgendaItem { AgendaItem(id: id, kind: .event, title: ["a": "Workshop", "b": "Call with Tom", "c": "Lunch", "d": "Interview"][id]!, time: Demo.at(a).formatted(date: .omitted, time: .shortened), color: id == "b" ? Demo.rose : Demo.blue, start: Demo.at(a), end: Demo.at(b)) }
            let busy = [ev("a", 9, 11), ev("b", 10, 10.5), ev("c", 12.5, 13.25), ev("d", 15.5, 16.5)]
            let p2 = DayPlan(items: busy, day: model.today, now: Demo.at(11.4))!
            check("overlaps sit side by side", p2.blocks[0].columns == 2 && p2.blocks[1].column == 1 && p2.blocks[2].columns == 1)
            check("free gaps found", p2.gaps.count == 2)
            let keepItems = model.items
            model.appearance = .light
            model.items = busy; model.section = .agenda
            model.forecast = Forecast(symbol: "cloud.sun", temperature: 7, days: [model.today: DayWeather(symbol: "cloud.sun", high: 9, low: 3, sunrise: 8.1, sunset: 16)])
            for (n, h) in [("dawn", 8.3), ("noon", 11.4), ("sunset", 16.0), ("night", 22.0)] {
                model.now = Demo.at(h); try? await Task.sleep(for: .milliseconds(n == "dawn" ? 1300 : 2200)); shot("light-" + n)
            }
            model.now = Date(); model.section = nil
            try? await Task.sleep(for: .milliseconds(700))
            await click(86, 366); check("weather opens Weather, bar stays folded", opened?.lastPathComponent == "Weather.app" && model.section == nil)
            shot("weather")
            model.forecast = nil; model.items = keepItems; model.appearance = .dark
            try? await Task.sleep(for: .milliseconds(700))
            check("all-day event shown", model.items.contains { $0.allDay })
            model.showAllDay = false
            check("all-day event hidden", !model.items.contains { $0.allDay } && model.items.count == 2)
            let notesY: CGFloat = 422
            await click(100, notesY); check("notes unfold", model.section == .notes && model.notes.count == 4)
            shot("notes")
            await click(120, 452 + 21); check("note opens", model.openedNote == "n0")
            await click(279, notesY); check("plus opens composer", model.composing == .notes)
            let field = panel.firstResponder as? NSTextView
            check("composer has the cursor", field != nil)
            field?.insertText("Call the <plumber> & ask", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(for: .milliseconds(200)); shot("composer")
            field?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try? await Task.sleep(for: .milliseconds(700))
            check("return saves note", model.notes.first?.title == "Call the <plumber> & ask" && model.composing == nil && model.drafts[.notes] == "")
            check("note text is escaped", NotesBridge.html("a<b\n\n&c") == "<div>a&lt;b</div><div><br></div><div>&amp;c</div>")
            model.handle(URL(string: "calendar-widget://quiet/on")!)
            try? await Task.sleep(for: .milliseconds(700))
            check("quiet folds everything", model.quiet && model.section == nil); shot("quiet")
            model.handle(URL(string: "calendar-widget://quiet/off")!)
            try? await Task.sleep(for: .milliseconds(700))
            check("quiet off restores notes", !model.quiet && model.section == .notes)
            await click(100, footerY); check("agenda replaces notes", model.section == .agenda)
            await click(100, footerY)

            // Reminders and quick add
            let remindersY: CGFloat = 470
            @MainActor func type(_ s: String) { (panel.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            @MainActor func enter() { (panel.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
            check("one overdue", model.overdueCount == 1); shot("bars")
            await click(100, remindersY); check("reminders unfold", model.section == .reminders); shot("reminders")
            await click(35, 500 + 21); check("tick reminder clears the dot", model.reminders[0].done && model.overdueCount == 0)
            await click(35, 500 + 21); check("untick", model.overdueCount == 1)
            await click(279, remindersY); type("Call the bank tomorrow 10:00")
            try? await Task.sleep(for: .milliseconds(200)); shot("quickadd"); enter()
            try? await Task.sleep(for: .milliseconds(600))
            let made = model.reminders.last
            check("quick reminder", made?.title == "Call the bank" && made?.hasTime == true && made?.due == model.cal.date(bySettingHour: 10, minute: 0, second: 0, of: model.cal.date(byAdding: .day, value: 1, to: model.today)!))
            await click(279, footerY); check("plus on Today", model.composing == .agenda); type("Lunch with Anna at 23:30")
            try? await Task.sleep(for: .milliseconds(200)); model.appearance = .light
            try? await Task.sleep(for: .milliseconds(300)); shot("quickadd-light"); enter()
            try? await Task.sleep(for: .milliseconds(600)); check("quick event", model.items.last?.title == "Lunch with Anna")
            let m = CalendarModel.meeting
            check("finds call links", m(["Join: https://us02web.zoom.us/j/123?pwd=x"])?.path == "/j/123" && m([nil, "https://teams.microsoft.com/l/meetup-join/abc"]) != nil)
            check("ignores other links", m(["https://zoom.us.evil.com/j/1", "http://meet.google.com/abc", "https://example.com/zoom.us/j/1", "https://support.zoom.us/hc/en"]) == nil)
            await click(100, footerY)
            try? await Task.sleep(for: .milliseconds(200))

            model.items = (1...9).map { AgendaItem(id: "x\($0)", kind: .event, title: "Event \($0) with quite a long title that should truncate", time: "09:00", color: Demo.rose) }
            home.y = f.minY + Theme.margin + cardHeight + 20
            panel.setFrameTopLeftPoint(home)
            await click(150, footerY)
            let bottom = cardRect(topLeft: NSPoint(x: panel.frame.minX, y: panel.frame.maxY)).minY - Accordion.height(model)
            check("stays on screen when unfolded low", bottom >= f.minY)
            shot("long")
            await click(150, footerY); check("returns to its place", abs(panel.frame.maxY - home.y) < 1)
            model.items = []; model.eventsAllowed = false; model.remindersAllowed = false; model.expanded = true
            try? await Task.sleep(for: .milliseconds(800)); shot("denied")
            NSApp.terminate(nil)
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
