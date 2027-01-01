import SwiftUI
import ServiceManagement

/// Stands in for `@State`, which is a macro in newer SDKs and needs full Xcode to compile.
final class Flag: ObservableObject { @Published var on = false }

enum Theme {
    static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
    static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static let ink = dynamic(rgb(0x1C2129), rgb(0xF1F3F7))
    static let soft = dynamic(rgb(0x525A67), rgb(0xB4BBC7))
    static let faint = dynamic(rgb(0x9FA6B2), rgb(0x666E7B))
    static let elapsed = dynamic(rgb(0x767E8C), rgb(0x9FA7B4))
    static let onAccent = dynamic(.white, rgb(0x14171C))
    static let bubble = dynamic(rgb(0xFDFDFE), rgb(0x2A2E37))
    static let edge = dynamic(rgb(0xFFFFFF, 0.65), rgb(0xFFFFFF, 0.14))
    /// Laid over the blurred wallpaper. Lower the alpha for a clearer card.
    static let glass = dynamic(rgb(0xFBFCFE, 0.50), rgb(0x14171D, 0.50))
    static let width: CGFloat = 340
    static let margin: CGFloat = 36         // room for the shadow
    static let row: CGFloat = 42
    static let maxRows = 5
    static let bar: CGFloat = 48
    static let alert = dynamic(rgb(0xC9302C), rgb(0xFF7A70))
    static let composer: CGFloat = 100, quickAdd: CGFloat = 72
    static let gridHeight: CGFloat = 264

    /// One accent per month: the card drifts through the seasons as you navigate.
    static let accents: [Color] = [0x4A7FB5, 0x7A6FB8, 0x3F8F7C, 0xCF6A8F, 0x4C9150, 0xC27F14,
                                   0xDC6238, 0xD04E50, 0xB0642C, 0xBF5228, 0x8A5A6B, 0x2B6C73].map {
        dynamic(rgb($0), rgb($0).blended(withFraction: 0.42, of: .white)!)
    }
}

struct CardView: View {
    @ObservedObject var model: CalendarModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { Theme.accents[model.monthIndex % 12] }
    private var glide: Animation? { reduceMotion ? nil : .smooth(duration: 0.38) }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 26).padding(.top, 24).padding(.bottom, 16)
            ZStack {
                switch model.mode {
                case .days: daysPage.transition(zoom)
                case .months: monthsPage.transition(zoom)
                case .years: yearsPage.transition(zoom)
                }
            }
            .frame(height: Theme.gridHeight)
            .padding(.horizontal, 18)
            .clipped()
            if model.quiet {
                quietBar.transition(.opacity)
            } else {
                bar(.agenda, hint: "events", add: "New event") { todaySummary }
                    .padding(.top, 10)
                if model.composing == .agenda && model.section == .agenda { quickAdd(.agenda) }
                Accordion(progress: model.foldOverride ?? (model.section == .agenda ? 1 : 0), rows: agendaRows, maxRows: Accordion.limit(model, .agenda),
                          flat: timeline, focusY: model.plan.map { CGFloat(model.listed.count) * Theme.row + $0.focusY })
                if model.showNotes {
                    bar(.notes, hint: "recent notes", add: "New note") { EmptyView() }
                    if model.composing == .notes && model.section == .notes { noteComposer.transition(slide) }
                    Accordion(progress: model.section == .notes ? 1 : 0, rows: noteRows, maxRows: Accordion.limit(model, .notes))
                }
                bar(.reminders, hint: "reminders", add: "New reminder") { reminderSummary }
                if model.composing == .reminders && model.section == .reminders { quickAdd(.reminders) }
                Accordion(progress: model.section == .reminders ? 1 : 0, rows: reminderRows, maxRows: Accordion.limit(model, .reminders))
            }
        }
        .frame(width: Theme.width)
        .background {
            ZStack {
                Frost().allowsHitTesting(false)
                Theme.glass
                LinearGradient(colors: [accent.opacity(0.10), accent.opacity(0)], startPoint: .topLeading, endPoint: .center)
                Sky(now: model.now, sunrise: model.sun.rise, sunset: model.sun.set).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
        }
        .clipShape(card)
        .overlay(card.strokeBorder(Theme.edge, lineWidth: 1).allowsHitTesting(false))
        .background(shadow)
        .contextMenu {
            Button("Go to Today") { withAnimation(glide) { model.goToday() } }
            Picker("Appearance", selection: $model.appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
            Toggle("Show All-Day Events", isOn: animated($model.showAllDay))
            Toggle("Show Notes", isOn: animated($model.showNotes))
            Toggle(model.showWeather && model.locationDenied ? "Show Weather (allow Location in System Settings)" : "Show Weather", isOn: animated($model.showWeather))
            Toggle("Quiet Mode", isOn: animated($model.quiet))
            Divider()
            Toggle("Open at Login", isOn: Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                catch { NSSound.beep() }
            }))
            Divider()
            Button("Quit Calendar Widget") { NSApp.terminate(nil) }
        }
        .padding(Theme.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func animated(_ b: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { b.wrappedValue }, set: { v in withAnimation(glide) { b.wrappedValue = v } })
    }

    private var card: RoundedRectangle { RoundedRectangle(cornerRadius: 30, style: .continuous) }

    /// Only the part outside the card is drawn, so the shadow never muddies the glass.
    private var shadow: some View {
        ZStack {
            card.fill(.black).shadow(color: .black.opacity(0.22), radius: 14, y: 7)
            card.fill(.black).blendMode(.destinationOut)
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }

    /// The outgoing page needs to know the direction before it leaves, hence the two steps.
    private func turn(_ n: Int) {
        model.peeked = nil
        model.direction = n
        DispatchQueue.main.async { withAnimation(glide) { model.step(n) } }
    }

    private var zoom: AnyTransition { .opacity.combined(with: .scale(scale: 0.94)) }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                switch model.mode {
                case .days:
                    title(model.cal.standaloneMonthSymbols[model.monthIndex], Theme.ink, hint: "Choose month") { model.mode = .months }
                    title(String(model.year), accent, hint: "Choose year") { model.mode = .years }
                case .months:
                    title(String(model.year), Theme.ink, hint: "Choose year") { model.mode = .years }
                case .years:
                    title("\(String(model.firstYearOnPage)) – \(String(model.firstYearOnPage + 11))", Theme.ink, hint: "Back to calendar") { model.mode = .days }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            if !model.isHome {
                IconButton(symbol: "circle.fill", size: 7, color: accent, label: "Go to today") { withAnimation(glide) { model.goToday() } }
                    .transition(.opacity)
            }
            IconButton(symbol: "chevron.left", size: 12, color: Theme.soft, label: "Previous") { turn(-1) }.modifier(SpringLoaded(model: model) { turn(-1) })
            IconButton(symbol: "chevron.right", size: 12, color: Theme.soft, label: "Next") { turn(1) }.modifier(SpringLoaded(model: model) { turn(1) })
        }
        .frame(height: 36)
        .padding(.trailing, -8)
    }

    private func title(_ s: String, _ color: Color, hint: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(glide) { action() } } label: {
            Text(s).font(.system(size: 27, weight: .light)).tracking(-0.4).contentTransition(.numericText()).foregroundStyle(color).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(hint)
    }

    // MARK: Pages

    private var daysPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(model.weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.soft).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 24)
            ZStack {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                    ForEach(model.gridDays, id: \.self) { day in
                        DayCell(day: day, model: model, accent: accent) { withAnimation(glide) { model.select(day) } }
                    }
                }
                .id(model.month)
                .transition(.asymmetric(
                    insertion: .modifier(active: PageTurn(side: Double(model.direction.signum())), identity: PageTurn(side: 0)),
                    removal: .modifier(active: PageTurn(side: -Double(model.direction.signum())), identity: PageTurn(side: 0))))
            }
            .frame(height: 240)
            .overlay(alignment: .topLeading) { peekBubble }
        }
    }

    /// What's on a date, shown while the pointer rests on it.
    @ViewBuilder private var peekBubble: some View {
        if let day = model.peeked, !model.quiet, let i = model.gridDays.firstIndex(of: day) {
            let found = model.peek(day), shown = Array(found.prefix(4)), more = found.count - shown.count
            if !found.isEmpty {
                let cell = (Theme.width - 36) / 7, width: CGFloat = 206
                let height = CGFloat(shown.count) * 19 + (more > 0 ? 17 : 0) + 18
                let row = i / 7, x = min(max((CGFloat(i % 7) + 0.5) * cell - width / 2, 0), cell * 7 - width)
                let y = row < 3 ? CGFloat(row + 1) * 40 : CGFloat(row) * 40 - height
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { e in
                        HStack(spacing: 7) {
                            if e.kind == .event { Capsule().fill(e.color).frame(width: 3, height: 11).frame(width: 9) }
                            else { Circle().strokeBorder(e.color, lineWidth: 1.5).frame(width: 9, height: 9) }
                            Text(e.title).font(.system(size: 11.5)).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            if let t = e.time ?? (e.hasTime ? e.due?.formatted(date: .omitted, time: .shortened) : nil) {
                                Text(t).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Theme.soft)
                            }
                        }
                        .frame(height: 19)
                    }
                    if more > 0 { Text("\(more) more").font(.system(size: 10.5)).foregroundStyle(Theme.soft).frame(height: 17).padding(.leading, 16) }
                }
                .padding(.horizontal, 10).padding(.vertical, 9)
                .frame(width: width)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.bubble).shadow(color: .black.opacity(0.22), radius: 9, y: 3))
                .offset(x: x, y: y)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    private var monthsPage: some View {
        let now = model.cal.dateComponents([.year, .month], from: model.today)
        return picker(Array(0..<12), label: { model.cal.shortStandaloneMonthSymbols[$0] },
                      current: { model.year == now.year && $0 + 1 == now.month }, chosen: { $0 == model.monthIndex },
                      tint: { Theme.accents[$0] }) { model.show(month: $0 + 1); model.mode = .days }
    }

    private var yearsPage: some View {
        let first = model.firstYearOnPage
        return picker(Array(first..<first + 12), label: { String($0) },
                      current: { $0 == model.cal.component(.year, from: model.today) }, chosen: { $0 == model.year },
                      tint: { _ in accent }) { model.show(year: $0); model.mode = .months }
    }

    private func picker(_ values: [Int], label: @escaping (Int) -> String, current: @escaping (Int) -> Bool,
                        chosen: @escaping (Int) -> Bool, tint: @escaping (Int) -> Color, pick: @escaping (Int) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(values, id: \.self) { v in
                PickerCell(text: label(v), current: current(v), chosen: chosen(v), tint: tint(v)) { withAnimation(glide) { pick(v) } }
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: Footer

    private var dayName: String {
        model.selected == model.today ? "Today" : model.selected.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func name(_ s: Section) -> String { s == .agenda ? dayName : s == .notes ? "Notes" : "Reminders" }

    /// One accordion header: title, a short summary, and buttons on the right.
    private func bar<S: View>(_ s: Section, hint: String, add: String, @ViewBuilder summary: () -> S) -> some View {
        let open = model.section == s, joinURL = s == .agenda ? joinable : nil
        // The next event gets a line of its own, so its name has room.
        let stacked = s == .agenda && model.selected == model.today && model.next != nil
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 8))
        return Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.12)) { model.section = open ? nil : s }
            if !open, s == .notes { model.loadNotes() }
        } label: {
            HStack(spacing: 8) {
                layout {
                    HStack(spacing: 7) {
                        Text(name(s)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink).fixedSize()
                        if s == .agenda { weatherLabel.hidden() }     // keeps the space; the real one sits on top
                    }
                    summary()
                }
                Spacer(minLength: joinURL == nil ? 34 : 88)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 26).frame(height: Theme.bar).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(open ? "Folds the \(hint) away" : "Unfolds your \(hint)")
        .overlay(alignment: .leading) {
            // Same layout with only the weather showing, so it can be a button of its own.
            if s == .agenda, model.forecast != nil {
                layout {
                    HStack(spacing: 7) {
                        Text(name(s)).font(.system(size: 13, weight: .semibold)).fixedSize().hidden()
                        Button { model.openWeather() } label: { weatherLabel.contentShape(Rectangle().inset(by: -4)) }
                            .buttonStyle(.plain).accessibilityHint("Opens the Weather app")
                    }
                    summary().hidden()
                }
                .padding(.leading, 26).padding(.trailing, joinURL == nil ? 80 : 134)
            }
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 4) {
                if let url = joinURL {
                    Button { _ = model.openURL(url) } label: {
                        Text("Join").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 11).frame(height: 24).background(Capsule().fill(accent)).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).help(url.host ?? "").transition(.opacity)
                }
                IconButton(symbol: "plus", size: 12, color: accent, label: add) { withAnimation(glide) { model.compose(s) } }
            }
            .padding(.trailing, 46)
        }
        .overlay(alignment: .top) { hairline }
    }

    /// Offered from half an hour before the call until it ends.
    private var joinable: URL? {
        guard model.selected == model.today, let n = model.next, n.start.timeIntervalSince(model.now) <= 30 * 60 else { return nil }
        return n.join
    }

    @ViewBuilder private var todaySummary: some View {
        if model.selected == model.today, let n = model.next {
            HStack(spacing: 4) {
                Text(n.title).lineLimit(1).truncationMode(.tail)
                Text(countdown(n)).foregroundStyle(accent).fixedSize()
            }
            .font(.system(size: 12)).foregroundStyle(Theme.soft).monospacedDigit()
        } else if model.eventsAllowed {
            let n = model.items.count
            Text(n == 0 ? (model.selected == model.today ? "All clear" : "No events") : n == 1 ? "1 event" : "\(n) events")
                .font(.system(size: 13)).foregroundStyle(Theme.soft)
        }
    }

    private func countdown(_ n: NextEvent) -> String {
        let minutes = Int((n.start.timeIntervalSince(model.now) / 60).rounded(.up))
        return minutes <= 0 ? "now" : minutes < 60 ? "in \(minutes) min" : "at " + n.start.formatted(date: .omitted, time: .shortened)
    }

    @ViewBuilder private var reminderSummary: some View {
        let late = model.overdueCount
        if late > 0 {
            HStack(spacing: 6) {
                Circle().fill(Theme.alert).frame(width: 7, height: 7)
                Text("\(late) overdue").font(.system(size: 13)).foregroundStyle(Theme.soft).monospacedDigit()
            }
        }
    }

    /// Now for today, high and low for the coming week, nothing beyond it.
    @ViewBuilder private var weatherLabel: some View {
        if let f = model.forecast, let d = f.days[model.selected] {
            let isToday = model.selected == model.today
            HStack(spacing: 3) {
                Image(systemName: isToday ? f.symbol : d.symbol).font(.system(size: 11))
                Text(isToday ? "\(f.temperature)°" : "\(d.high)° / \(d.low)°").font(.system(size: 12)).monospacedDigit()
            }
            .foregroundStyle(Theme.soft).fixedSize().help("High \(d.high)°, low \(d.low)°. Click for the Weather app. Data by Open-Meteo.com")
        }
    }

    private var slide: AnyTransition { .opacity.combined(with: .move(edge: .top)) }

    // MARK: Quick add

    private func quickAdd(_ s: Section) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            field(s, placeholder: s == .agenda ? "Lunch with Anna Friday 1pm" : "Call the bank tomorrow 10:00").frame(height: 20)
            HStack {
                Text(model.saveFailed ? "Couldn't save. Your text is still here." : preview(s))
                    .font(.system(size: 11)).foregroundStyle(model.saveFailed ? Theme.alert : Theme.soft).lineLimit(1)
                Spacer()
                saveButton(s, "Add")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Theme.quickAdd - 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.ink.opacity(0.06)))
        .padding(.horizontal, 18)
        .frame(height: Theme.quickAdd, alignment: .top)
        .transition(slide)
    }

    /// Says how the text was understood, before anything is saved.
    private func preview(_ s: Section) -> String {
        guard !(model.drafts[s] ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { return "Type a name, and a day or time if you like" }
        let q = model.parsed(s)
        guard let d = q.date ?? (s == .agenda ? model.selected : nil) else { return "No date" }
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        let sameYear = model.cal.isDate(d, equalTo: model.today, toGranularity: .year)
        let day = d.formatted(sameYear ? style : style.year())
        if q.hasTime {
            let end = s == .agenda ? " to " + d.addingTimeInterval(q.duration).formatted(date: .omitted, time: .shortened) : ""
            return "\(day), \(d.formatted(date: .omitted, time: .shortened))\(end)"
        }
        return s == .agenda ? "\(day), all day" + (model.showAllDay ? "" : " (hidden by your filter)") : day
    }

    private func field(_ s: Section, placeholder: String) -> some View {
        NoteField(text: Binding(get: { model.drafts[s] ?? "" }, set: { model.drafts[s] = $0 }),
                  submit: { withAnimation(glide) { model.save(s) } }, cancel: { withAnimation(glide) { model.composing = nil } }, label: placeholder)
            .overlay(alignment: .topLeading) {
                if (model.drafts[s] ?? "").isEmpty {
                    Text(placeholder).font(.system(size: 13)).foregroundStyle(Theme.faint).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    private func saveButton(_ s: Section, _ title: String) -> some View {
        Button { withAnimation(glide) { model.save(s) } } label: {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(model.saving)
    }

    private var hairline: some View { Rectangle().fill(Theme.ink.opacity(0.09)).frame(height: 1).padding(.horizontal, 26) }

    private var quietBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "moon.fill").font(.system(size: 11)).foregroundStyle(accent)
            Text("Quiet").font(.system(size: 13)).foregroundStyle(Theme.soft)
            Spacer()
        }
        .padding(.horizontal, 26).frame(height: Theme.bar)
        .overlay(alignment: .top) { hairline }
        .padding(.top, 10)
    }

    private var agendaRows: [Row] {
        var out = model.listed.map { item in
            Row(id: item.id, view: AnyView(AgendaRow(item: item, open: { model.open(item) }) { withAnimation(.smooth(duration: 0.25)) { model.toggle(item) } }))
        }
        if !model.eventsAllowed { out.append(settingsRow("Allow access to Calendars", "Privacy_Calendars")) }
        if let plan = model.plan {
            // While folding, each pleat shows its own slice of the timeline.
            for i in 0..<plan.pleats {
                out.append(Row(id: "slice\(i)", view: AnyView(
                    TimelineView_(plan: plan, now: model.now, open: { _ in }).offset(y: -CGFloat(i) * Theme.row)
                        .frame(height: Theme.row, alignment: .top).clipped().allowsHitTesting(false).accessibilityHidden(true))))
            }
        }
        if out.isEmpty { out.append(textRow(model.selected == model.today ? "No events today" : "No events on this day")) }
        return out
    }

    /// The live timeline, which takes over from the slices once the paper is flat.
    private var timeline: Accordion.Flat? {
        model.plan.map { plan in Accordion.Flat(rows: plan.pleats, view: AnyView(TimelineView_(plan: plan, now: model.now, open: { model.open($0) }))) }
    }

    private var reminderRows: [Row] {
        if !model.remindersAllowed { return [settingsRow("Allow access to Reminders", "Privacy_Reminders")] }
        if model.reminders.isEmpty { return [textRow("Nothing to do")] }
        return model.reminders.map { item in
            var shown = item
            let late = item.overdue(at: model.now)
            shown = AgendaItem(id: item.id, kind: .reminder, title: item.title, time: dueText(item), color: item.color, done: item.done)
            return Row(id: item.id, view: AnyView(AgendaRow(item: shown, late: late, drag: { model.dragging = item.id; model.peeked = nil }, open: {}) { withAnimation(.smooth(duration: 0.25)) { model.toggle(item) } }))
        }
    }

    private func dueText(_ item: AgendaItem) -> String? {
        guard let d = item.due else { return nil }
        let time = d.formatted(date: .omitted, time: .shortened)
        if model.cal.isDate(d, inSameDayAs: model.today) { return item.hasTime ? time : "Today" }
        let days = model.cal.dateComponents([.day], from: model.today, to: model.cal.startOfDay(for: d)).day!
        let day = days == 1 ? "Tomorrow" : days == -1 ? "Yesterday" : (2...6).contains(days) ? d.formatted(.dateTime.weekday(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated))
        return item.hasTime && days > 0 ? "\(day) \(time)" : day
    }

    // MARK: Notes

    private var noteComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            field(.notes, placeholder: "Write a note").frame(height: 50)
            HStack {
                Text(model.saveFailed ? "Couldn't save. Your text is still here." : "Return saves, Option-Return adds a line")
                    .font(.system(size: 11)).foregroundStyle(model.saveFailed ? Theme.ink : Theme.soft)
                Spacer()
                saveButton(.notes, model.saving ? "Saving" : "Save")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(height: 92)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.ink.opacity(0.06)))
        .padding(.horizontal, 18).padding(.bottom, 8)
        .frame(height: Theme.composer, alignment: .top)
    }

    private var noteRows: [Row] {
        switch model.notesState {
        case .denied: return [settingsRow("Allow access to Notes", "Privacy_Automation")]
        case .failed: return [textRow("Couldn't read Notes. Fold and unfold to retry.")]
        case .idle, .loading: return [textRow("Reading your notes")]
        case .ready:
            if model.notes.isEmpty { return [textRow("No notes yet")] }
            return model.notes.map { n in Row(id: n.id, view: AnyView(NoteRow(note: n, accent: accent) { model.open(n) })) }
        }
    }

    private func textRow(_ s: String) -> Row {
        Row(id: "text", view: AnyView(Text(s).font(.system(size: 13)).foregroundStyle(Theme.soft)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26)))
    }

    private func settingsRow(_ s: String, _ pane: String) -> Row {
        Row(id: pane, view: AnyView(
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            } label: {
                HStack {
                    Text(s).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 26).frame(height: Theme.row).contentShape(Rectangle())
            }.buttonStyle(.plain)))
    }
}

struct Row: Identifiable { let id: String; let view: AnyView }

struct NoteRow: View {
    let note: NoteItem, accent: Color
    let open: () -> Void
    @StateObject private var hover = Flag()

    private var when: String {
        Calendar.current.isDate(note.modified, inSameDayAs: Clock.now()) ? note.modified.formatted(date: .omitted, time: .shortened)
            : note.modified.formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Text(note.title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                Text(when).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.soft)
            }
            .padding(.horizontal, 26).frame(height: Theme.row)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accent.opacity(hover.on ? 0.14 : 0)).padding(.horizontal, 16).padding(.vertical, 3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }.help("Open in Notes")
    }
}

/// Plain multi-line text entry: Return saves, Option-Return adds a line, Escape closes.
struct NoteField: NSViewRepresentable {
    @Binding var text: String
    let submit: () -> Void, cancel: () -> Void
    let label: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteField
        init(_ p: NoteField) { parent = p }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { parent.text = v.string } }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.insertNewline(_:)): parent.submit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel(); return true
            default: return false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Takes the cursor as soon as it is really on screen.
    final class Holder: NSView {
        weak var field: NSTextView?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window, let field { window.makeFirstResponder(field) }
        }
    }

    func makeNSView(context: Context) -> Holder {
        let scroll = NSTextView.scrollableTextView(), v = scroll.documentView as! NSTextView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        v.drawsBackground = false
        v.isRichText = false
        v.allowsUndo = true
        v.font = .systemFont(ofSize: 13)
        v.textColor = NSColor(Theme.ink)
        v.insertionPointColor = NSColor(Theme.ink)
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.delegate = context.coordinator
        v.string = text
        v.setAccessibilityLabel(label)
        let holder = Holder()
        holder.field = v
        scroll.autoresizingMask = [.width, .height]
        holder.addSubview(scroll)
        return holder
    }

    func updateNSView(_ holder: Holder, context: Context) {
        context.coordinator.parent = self
        if let v = holder.field, v.string != text { v.string = text }
    }
}

/// Blurs whatever is behind the window, i.e. the wallpaper.
struct Frost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Accordion

/// Each row is one pleat of folded paper; `progress` flattens them from edge-on (0) to flat (1).
struct Accordion: View, Animatable {
    var progress: CGFloat
    let rows: [Row]
    let maxRows: CGFloat
    struct Flat { let rows: Int, view: AnyView }
    var flat: Flat?                 // replaces the last rows once unfolded
    var focusY: CGFloat?            // scrolled into view on opening

    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    /// Fewer rows are listed while typing, so the card keeps to a sensible height.
    static func limit(_ m: CalendarModel, _ s: Section) -> CGFloat { CGFloat(m.composing == s ? (s == .notes ? 3 : 4) : Theme.maxRows) }

    /// Height added to the card by whichever section is open.
    static func height(_ m: CalendarModel) -> CGFloat {
        guard let s = m.section else { return 0 }
        let count = switch s {
        case .agenda: m.listed.count + (m.plan?.pleats ?? 0) + (m.eventsAllowed ? 0 : 1)
        case .notes: m.notesState == .ready ? m.notes.count : 1
        case .reminders: m.reminders.count
        }
        return visible(max(1, count), limit(m, s)) * Theme.row + 20 + (m.composing != s ? 0 : s == .notes ? Theme.composer : Theme.quickAdd)
    }

    /// A half row peeks out when there is more to scroll to.
    static func visible(_ n: Int, _ limit: CGFloat) -> CGFloat { CGFloat(n) > limit ? limit - 0.5 : CGFloat(n) }

    var body: some View {
        let p = min(max(progress, 0), 1), angle = (1 - p) * 89.5, squash = cos(angle * .pi / 180)
        let live = p > 0.999 ? flat : nil
        ScrollViewReader { reader in
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(Array(rows.dropLast(live?.rows ?? 0).enumerated()), id: \.element.id) { i, row in
                    let even = i % 2 == 0
                    row.view
                        .frame(width: Theme.width, height: Theme.row)
                        .overlay(Color.black.opacity((1 - p) * (even ? 0.18 : 0.05)).allowsHitTesting(false))
                        .rotation3DEffect(.degrees(even ? -angle : angle), axis: (1, 0, 0), anchor: even ? .top : .bottom, perspective: 0.35)
                        .frame(height: Theme.row * squash, alignment: even ? .top : .bottom)
                }
                if let live { live.view }
            }
            .background(alignment: .top) {
                VStack(spacing: 0) { Color.clear.frame(height: max(0, (focusY ?? 0) - 1)); Color.clear.frame(height: 1).id("focus") }
            }
        }
        // Already open when it appears, as after Quiet Mode
        .onAppear { if live != nil, focusY != nil { DispatchQueue.main.async { reader.scrollTo("focus", anchor: .center) } } }
        .onChange(of: live != nil) { _, open in if open, focusY != nil { withAnimation(.smooth(duration: 0.4)) { reader.scrollTo("focus", anchor: .center) } } }
        }
        .scrollIndicators(.never)
        .scrollDisabled(CGFloat(rows.count) <= maxRows)
        .frame(height: Self.visible(rows.count, maxRows) * Theme.row * squash)
        .padding(.top, 6 * p).padding(.bottom, 14 * p)
        .opacity(p < 0.02 ? 0 : 1)
        .clipped()
        .allowsHitTesting(p > 0.9)
        .accessibilityHidden(p < 0.5)
    }
}

struct AgendaRow: View {
    let item: AgendaItem
    var late = false
    var drag: () -> Void = {}
    let open: () -> Void
    let toggle: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        if item.kind == .event {
            Button(action: open) {
                content
                    .frame(height: Theme.row)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(item.color.opacity(hover.on ? 0.16 : 0)).padding(.horizontal, 16).padding(.vertical, 3))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hover.on = $0 }
            .help("Open \(item.title) in Calendar").accessibilityHint("Opens in Calendar")
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 12) {
            if item.kind == .event {
                Capsule().fill(item.color).frame(width: 3, height: 18).frame(width: 18)
            } else {
                Button(action: toggle) {
                    ZStack {
                        Circle().strokeBorder(item.color, lineWidth: 1.5)
                        if item.done {
                            Circle().fill(item.color)
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 18, height: 18).padding(6).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(-6)
                .accessibilityLabel(item.done ? "Mark \(item.title) as not done" : "Complete \(item.title)")
            }
            if item.kind == .reminder {
                // Only the text can be dragged, so the circle always takes a plain click.
                HStack(spacing: 12) { words }.frame(height: Theme.row).contentShape(Rectangle())
                    .onDrag { drag(); return NSItemProvider(object: item.title as NSString) }
            } else {
                words
            }
        }
        .padding(.horizontal, 26)
    }

    @ViewBuilder private var words: some View {
            Text(item.title).font(.system(size: 13)).strikethrough(item.done, color: Theme.soft)
                .foregroundStyle(item.done ? Theme.soft : Theme.ink).lineLimit(1).help(item.kind == .event ? "Open \(item.title) in Calendar" : "\(item.title). Drag onto a date to reschedule.")
            Spacer(minLength: 8)
            if let t = item.time { Text(t).font(.system(size: 12)).monospacedDigit().foregroundStyle(late ? Theme.alert : Theme.soft) }
    }
}

// MARK: - Cells

/// A page swinging in or out on its far edge, like the paper fold turned sideways.
struct PageTurn: ViewModifier, Animatable {
    var side: Double        // -1 left, 0 flat, 1 right
    var animatableData: Double { get { side } set { side = newValue } }
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(side * 58), axis: (0, 1, 0), anchor: side < 0 ? .trailing : .leading, perspective: 0.45)
            .offset(x: side * 70)
            .opacity(max(0, 1 - abs(side) * 2))     // one page is gone before the next appears
    }
}

/// Holding a dragged reminder over an arrow turns the page, so any month can be reached.
struct SpringLoaded: ViewModifier {
    let model: CalendarModel
    let turn: () -> Void
    @StateObject private var target = Flag()

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.plainText], isTargeted: $target.on) { _ in false }
            .task(id: target.on) {
                while target.on, model.dragging != nil {
                    try? await Task.sleep(for: .milliseconds(700))
                    if Task.isCancelled || !target.on { return }
                    turn()
                }
            }
    }
}

struct DayCell: View {
    let day: Date
    @ObservedObject var model: CalendarModel
    let accent: Color
    let action: () -> Void
    @StateObject private var hover = Flag()
    @StateObject private var target = Flag()

    var body: some View {
        let inMonth = model.cal.isDate(day, equalTo: model.month, toGranularity: .month)
        let isToday = day == model.today, isSelected = day == model.selected
        let elapsed = inMonth && day < model.today && model.cal.isDate(day, equalTo: model.today, toGranularity: .month)
        let dots = model.quiet ? [] : model.dots[day] ?? []
        Button(action: action) {
            ZStack {
                if isToday { Circle().fill(accent).frame(width: 34, height: 34).opacity(inMonth ? 1 : 0.35) }
                else if isSelected { Circle().strokeBorder(accent, lineWidth: 1.5).frame(width: 34, height: 34) }
                else if hover.on { Circle().fill(accent.opacity(0.10)).frame(width: 34, height: 34) }
                if target.on { Circle().strokeBorder(accent, lineWidth: 2).background(Circle().fill(accent.opacity(0.25))).frame(width: 38, height: 38) }
                Text(String(model.cal.component(.day, from: day)))
                    .font(.system(size: 14, weight: isToday ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(isToday ? Theme.onAccent : !inMonth ? Theme.faint : elapsed ? Theme.elapsed : model.cal.isDateInWeekend(day) ? Theme.soft : Theme.ink)
                HStack(spacing: 2.5) {
                    ForEach(Array(dots.enumerated()), id: \.offset) { _, c in
                        Circle().fill(isToday ? Theme.onAccent : c).frame(width: 3.5, height: 3.5)
                    }
                }
                .offset(y: 11.5).opacity(!inMonth ? 0.35 : elapsed ? 0.55 : 1)
            }
            .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0; let inside = $0; withAnimation(.easeOut(duration: 0.15)) { model.hover(day, inside) } }
        .onDrop(of: [.plainText], isTargeted: $target.on) { _ in
            guard let id = model.dragging else { return false }
            model.dragging = nil
            return model.reschedule(id, to: day)
        }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (dots.isEmpty ? "" : ", has events"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PickerCell: View {
    let text: String, current: Bool, chosen: Bool, tint: Color
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 15, weight: current ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(current ? Theme.onAccent : Theme.ink)
                .frame(maxWidth: .infinity).frame(height: 58)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    if current { shape.fill(tint) } else if hover.on { shape.fill(tint.opacity(0.12)) }
                    if chosen && !current { shape.strokeBorder(tint, lineWidth: 1.5) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }
    }
}

struct IconButton: View {
    let symbol: String, size: CGFloat, color: Color, label: String
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.ink.opacity(hover.on ? 0.06 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }.help(label).accessibilityLabel(label)
    }
}
