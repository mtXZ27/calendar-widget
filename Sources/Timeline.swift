import SwiftUI

/// Lays a day out as blocks on an hour axis, with overlaps side by side and free gaps marked.
struct DayPlan {
    struct Block: Identifiable { let item: AgendaItem, y: CGFloat, height: CGFloat; var column = 0, columns = 1; var id: String { item.id } }
    struct Gap: Identifiable { let y: CGFloat, height: CGFloat, text: String; var id: CGFloat { y } }

    static let hour: CGFloat = 36, top: CGFloat = 8
    let first: Int, last: Int
    var blocks: [Block] = []
    var gaps: [Gap] = []
    let nowY: CGFloat?
    let day: Date

    /// Whole pleats, so the folded and flat versions line up.
    var pleats: Int { Int((((CGFloat(last - first) * Self.hour) + 2 * Self.top) / Theme.row).rounded(.up)) }
    var height: CGFloat { CGFloat(pleats) * Theme.row }
    var focusY: CGFloat { nowY ?? blocks.first.map { $0.y + 40 } ?? 0 }

    init?(items: [AgendaItem], day: Date, now: Date, cal: Calendar = .current) {
        let timed = items.filter { !$0.allDay && $0.start != nil && $0.end != nil }.sorted { ($0.start!, $0.end!) < ($1.start!, $1.end!) }
        guard !timed.isEmpty else { return nil }
        let next = cal.date(byAdding: .day, value: 1, to: day)!
        func hours(_ d: Date) -> CGFloat {
            if d <= day { return 0 }
            if d >= next { return 24 }
            let c = cal.dateComponents([.hour, .minute], from: d)
            return CGFloat(c.hour!) + CGFloat(c.minute!) / 60
        }
        let isToday = now >= day && now < next
        let starts = timed.map { hours($0.start!) } + (isToday ? [hours(now)] : [])
        let ends = timed.map { hours($0.end!) } + (isToday ? [hours(now)] : [])
        let first = min(9, Int(starts.min()!)), last = min(24, max(17, Int(ends.max()!.rounded(.up))))
        self.first = first; self.last = last; self.day = day
        func y(_ h: CGFloat) -> CGFloat { Self.top + (h - CGFloat(first)) * Self.hour }
        nowY = isToday ? y(hours(now)) : nil

        // Events that touch share the width; a cluster ends when nothing overlaps the next one.
        var cluster: [Block] = [], columnEnds: [CGFloat] = [], clusterEnd: CGFloat = -1
        func flush() { blocks += cluster.map { var b = $0; b.columns = columnEnds.count; return b }; cluster = []; columnEnds = [] }
        var busyUntil: CGFloat?
        for item in timed {
            let s = hours(item.start!), e = max(s, hours(item.end!))
            if let b = busyUntil, s - b >= 0.75 {
                let minutes = Int(((s - b) * 60).rounded())
                gaps.append(Gap(y: y(b), height: (s - b) * Self.hour, text: Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) + " free"))
            }
            busyUntil = max(busyUntil ?? 0, e)
            var b = Block(item: item, y: min(y(s), y(24) - 18), height: max(18, (e - s) * Self.hour - 2))
            if b.y >= clusterEnd { flush() }
            let c = columnEnds.firstIndex { $0 <= b.y } ?? columnEnds.count
            if c == columnEnds.count { columnEnds.append(0) }
            columnEnds[c] = b.y + b.height
            b.column = c
            clusterEnd = max(cluster.isEmpty ? 0 : clusterEnd, b.y + b.height)
            cluster.append(b)
        }
        flush()
    }
}

struct TimelineView_: View {
    let plan: DayPlan, now: Date
    let open: (AgendaItem) -> Void
    private let axis: CGFloat = 74, trailing: CGFloat = 22

    var body: some View {
        let width = Theme.width - axis - trailing
        ZStack(alignment: .topLeading) {
            ForEach(plan.first...plan.last, id: \.self) { h in
                let y = DayPlan.top + CGFloat(h - plan.first) * DayPlan.hour
                Rectangle().fill(Theme.ink.opacity(0.07)).frame(width: width, height: 1).offset(x: axis, y: y)
                if plan.nowY.map({ abs($0 - y) > 9 }) ?? true {
                    label(Calendar.current.date(bySettingHour: h % 24, minute: 0, second: 0, of: plan.day)!.formatted(date: .omitted, time: .shortened), Theme.soft, y)
                }
            }
            ForEach(plan.gaps) { g in
                Text(g.text).font(.system(size: 10.5)).foregroundStyle(Theme.soft)
                    .frame(width: width, height: g.height).offset(x: axis, y: g.y)
            }
            ForEach(plan.blocks) { b in
                let w = (width - CGFloat(b.columns - 1) * 3) / CGFloat(b.columns)
                BlockView(block: b, past: (b.item.end ?? now) <= now) { open(b.item) }
                    .frame(width: w, height: b.height)
                    .offset(x: axis + CGFloat(b.column) * (w + 3), y: b.y + 1)
            }
            if let y = plan.nowY {
                label(now.formatted(date: .omitted, time: .shortened), Theme.alert, y, .semibold)
                Rectangle().fill(Theme.alert).frame(width: width, height: 1.5).offset(x: axis, y: y - 0.75).allowsHitTesting(false)
                Circle().fill(Theme.alert).frame(width: 7, height: 7).offset(x: axis - 3.5, y: y - 3.5)
            }
        }
        .frame(width: Theme.width, height: plan.height, alignment: .topLeading)
    }

    private func label(_ s: String, _ c: Color, _ y: CGFloat, _ w: Font.Weight = .regular) -> some View {
        Text(s).font(.system(size: 10, weight: w)).monospacedDigit().foregroundStyle(c).fixedSize()
            .frame(width: axis - 26 - 8, height: 14, alignment: .leading).offset(x: 26, y: y - 7)
    }
}

private struct BlockView: View {
    let block: DayPlan.Block, past: Bool
    let open: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 7) {
                Capsule().fill(block.item.color).frame(width: 3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(block.item.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    if block.height >= 33, let t = block.item.time { Text(t).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Theme.soft).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).padding(.vertical, block.height < 24 ? 1 : 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(block.item.color.opacity(hover.on ? 0.36 : 0.22)))
            .opacity(past ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }
        .help("Open \(block.item.title) in Calendar")
        .accessibilityLabel("\(block.item.title), \(block.item.time ?? "")").accessibilityHint("Opens in Calendar")
    }
}
