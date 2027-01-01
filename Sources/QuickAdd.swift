import Foundation

/// Turns "Lunch with Anna Friday 1pm" into a title, a day and a time.
struct QuickAdd: Equatable {
    var title: String
    var date: Date?             // nil when nothing date-like was typed
    var hasTime = false
    var duration: TimeInterval = 3600

    private static let clock = #"\b(noon|midday|midnight|tonight|morning|afternoon|evening|\d{1,2}[:.]\d{2}(\s*[ap]\.?m\b\.?)?|\d{1,2}\s*[ap]\.?m\b\.?|(?<=at )\d{1,2})"#
    private static let joiners = #"\b(at|on|by|from|to|until|till|due|this|in the)\b|[-–,]"#

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let weekday = #"\b(sun|mon|tue|wed|thu|fri|sat)(day|sday|nesday|rsday|urday|s|rs|r)?\b"#
    private static let dayWord = #"\b(today|tonight|tomorrow|next)\b"#

    /// `base` is the day assumed when only a time is typed.
    static func parse(_ raw: String, base: Date, now: Date = Date(), cal: Calendar = .current) -> QuickAdd {
        let text = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let ns = text as NSString
        let today = cal.startOfDay(for: now)
        var used: [NSRange] = [], day: Date?, time: DateComponents?, duration: TimeInterval = 3600, exact: Date?

        // "in 20 minutes", "in 3 days"
        if let m = find(#"\bin (\d{1,3}|an?) (min|minute|hour|hr|day|week)s?\b"#, text) {
            let word = ns.substring(with: m.range(at: 1)).lowercased(), n = Int(word) ?? 1
            switch ns.substring(with: m.range(at: 2)).lowercased() {
            case "min", "minute": exact = now.addingTimeInterval(Double(n) * 60)
            case "hour", "hr": exact = now.addingTimeInterval(Double(n) * 3600)
            case "day": day = cal.date(byAdding: .day, value: n, to: today)
            default: day = cal.date(byAdding: .day, value: 7 * n, to: today)
            }
            used.append(m.range)
        }

        let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        for m in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) where exact == nil {
            guard let d = m.date, !used.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else { continue }
            let piece = ns.substring(with: m.range)
            let timed = find(clock, piece) != nil
            let rest = piece.replacingOccurrences(of: clock, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: joiners, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
            var took = false
            if !rest.isEmpty || piece.lowercased().contains("tonight"), day == nil {
                var found = cal.startOfDay(for: d)
                if let w = find(weekday, piece), piece.rangeOfCharacter(from: .decimalDigits) == nil || timed {
                    // Work weekdays out here: the detector is unreliable for them.
                    let i = weekdays.firstIndex(of: (piece as NSString).substring(with: w.range(at: 1)).lowercased())! + 1
                    if cal.component(.weekday, from: found) != i || found < today {
                        found = cal.nextDate(after: today, matching: DateComponents(weekday: i), matchingPolicy: .nextTime)!
                    }
                } else if found < today, find(#"\b\d{4}\b|yesterday|last"#, piece) == nil {
                    found = cal.date(byAdding: .year, value: 1, to: found)!     // "24 December" means the next one
                }
                day = found
                took = true
            }
            if timed, time == nil {
                time = cal.dateComponents([.hour, .minute], from: d)
                if find(#"\d\s*[ap]\.?m\b"#, piece) == nil, let c = find(#"\b(\d{1,2})[:.](\d{2})\b"#, piece),
                   let h = Int((piece as NSString).substring(with: c.range(at: 1))), let n = Int((piece as NSString).substring(with: c.range(at: 2))), h < 24, n < 60 {
                    time = DateComponents(hour: h, minute: n)       // 10:15 means 10:15, not 22:15
                }
                if m.duration > 0 { duration = m.duration }
                took = true
            }
            if took { used.append(m.range) }
        }

        // "at 5" on its own: read 1 to 7 as afternoon, 8 to 12 as written
        if exact == nil, time == nil, let m = find(#"\bat (\d{1,2})(?![\d:./])\b"#, text), let h = Int(ns.substring(with: m.range(at: 1))), h <= 23, h > 0,
           !used.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            time = DateComponents(hour: h < 8 ? h + 12 : h, minute: 0)
            used.append(m.range)
        }

        if exact == nil, day == nil, let m = find(#"\b(mon|tue|wed|thu|fri)(day|s|sday|nesday|rs|r|rsday)?\b"#, text) {
            let i = weekdays.firstIndex(of: ns.substring(with: m.range(at: 1)).lowercased())! + 1
            day = cal.nextDate(after: today, matching: DateComponents(weekday: i), matchingPolicy: .nextTime)
            used.append(m.range)
        }

        var title = text
        for r in used.sorted(by: { $0.location > $1.location }) { title = (title as NSString).replacingCharacters(in: r, with: " ") }
        title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[\s,]+$|^[\s,]+"#, with: "", options: .regularExpression)
        if !used.isEmpty {
            title = title.replacingOccurrences(of: #"\s+(at|on|by|from|due|this)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        if title.isEmpty {      // the detector swallows words like "Dinner" in "Dinner tonight"
            for p in [clock, weekday, dayWord, joiners] { title = (title.isEmpty ? text : title).replacingOccurrences(of: p, with: " ", options: [.regularExpression, .caseInsensitive]) }
            title = title.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
            if title.rangeOfCharacter(from: .letters) == nil { title = text }
        }

        if let exact { return QuickAdd(title: title, date: exact, hasTime: true, duration: 3600) }
        guard day != nil || time != nil else { return QuickAdd(title: title) }
        guard let time else { return QuickAdd(title: title, date: day) }
        var at = cal.date(bySettingHour: time.hour!, minute: time.minute!, second: 0, of: day ?? base)!
        if day == nil, cal.isDate(base, inSameDayAs: now), at < now { at = cal.date(byAdding: .day, value: 1, to: at)! }
        return QuickAdd(title: title, date: at, hasTime: true, duration: duration)
    }

    private static func find(_ pattern: String, _ s: String) -> NSTextCheckingResult? {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive).firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }
}
