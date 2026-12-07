import Foundation

/// A temporal expression found in natural language (Indonesian or English).
public struct DateExpression: Sendable, Equatable {
    public enum Precision: String, Sendable, Codable {
        /// Specific date and clock time ("besok pukul 09.00").
        case exactTime
        /// Specific calendar day without time ("Senin depan").
        case day
        /// A span of days ("minggu depan", "akhir minggu").
        case range
        /// A whole month ("bulan depan").
        case month
        /// Depends on another event ("sebelum rapat").
        case relativeToEvent
    }

    /// Best start date. For `.day` it is the start of that day, for `.exactTime` the exact moment.
    public var date: Date?
    /// End of span for `.range` / `.month` precision.
    public var rangeEnd: Date?
    public var hasTime: Bool
    public var isDeadline: Bool
    public var precision: Precision
    /// True for vague expressions such as "akhir bulan" or part-of-day words.
    public var isApproximate: Bool
    /// "rapat", "meeting"… when precision is `.relativeToEvent`.
    public var anchorEvent: String?
    /// Lower-cased fragments that were recognised as temporal (used to clean task titles).
    public var matchedFragments: [String]

    /// Whether a human should confirm before this is stored as a firm date (spec §9.1).
    public var needsConfirmation: Bool {
        isApproximate || precision == .range || precision == .month || precision == .relativeToEvent
    }

    /// Date to use as a *suggested* due date (end of span for ranges). Never use it silently when `needsConfirmation`.
    public var suggestedDueDate: Date? { rangeEnd ?? date }
}

/// Deterministic bilingual natural-language date parser. Works offline, honours the user's
/// calendar/time zone, and never invents a precise date when the text is vague.
public struct NaturalDateParser: Sendable {
    public let calendar: Calendar
    public let now: Date

    public init(calendar: Calendar = .current, now: Date = Date()) {
        self.calendar = calendar
        self.now = now
    }

    // MARK: Vocabulary

    static let weekdays: [(names: [String], weekday: Int)] = [
        (["senin", "monday", "mon"], 2), (["selasa", "tuesday", "tue", "tues"], 3), (["rabu", "wednesday", "wed"], 4),
        (["kamis", "thursday", "thu", "thur", "thurs"], 5), (["jumat", "jum'at", "jumaat", "friday", "fri"], 6),
        (["sabtu", "saturday", "sat"], 7), (["minggu", "ahad", "sunday", "sun"], 1),
    ]

    static let months: [(names: [String], month: Int)] = [
        (["januari", "january", "jan"], 1), (["februari", "pebruari", "february", "feb"], 2), (["maret", "march", "mar"], 3),
        (["april", "apr"], 4), (["mei", "may"], 5), (["juni", "june", "jun"], 6), (["juli", "july", "jul"], 7),
        (["agustus", "august", "agu", "agt", "aug"], 8), (["september", "sept", "sep"], 9), (["oktober", "october", "okt", "oct"], 10),
        (["november", "nopember", "nov"], 11), (["desember", "december", "des", "dec"], 12),
    ]

    static let numberWords: [String: Int] = [
        "satu": 1, "se": 1, "sehari": 1, "dua": 2, "tiga": 3, "empat": 4, "lima": 5, "enam": 6, "tujuh": 7,
        "delapan": 8, "sembilan": 9, "sepuluh": 10, "one": 1, "a": 1, "an": 1, "two": 2, "three": 3, "four": 4,
        "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    ]

    static let eventAnchors = ["rapat", "meeting", "pertemuan", "presentasi", "presentation", "ujian", "exam", "sidang", "kelas", "class", "call", "webinar", "seminar"]

    // MARK: Parsing

    public func parse(_ input: String) -> DateExpression? {
        let text = " " + input.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        var fragments: [String] = []
        var day: Date?
        var rangeEnd: Date?
        var precision: DateExpression.Precision = .day
        var approximate = false
        var anchor: String?

        let isDeadline = firstMatch(#"\b(sebelum|paling lambat|selambat-lambatnya|maksimal|batas waktu|deadline|tenggat|jatuh tempo|by|before|due|no later than)\b"#, in: text) != nil

        // Relative to an event: "sebelum rapat", "before the meeting"
        let anchorPattern = #"\b(sebelum|before)\s+(the\s+|my\s+|acara\s+)?("# + Self.eventAnchors.joined(separator: "|") + #")\b"#
        if let m = firstMatch(anchorPattern, in: text) {
            anchor = m.groups[2]
            fragments.append(m.whole)
            precision = .relativeToEvent
        }

        // --- Day resolution (ordered by specificity) ---
        if day == nil, let m = firstMatch(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, in: text),
           let y = Int(m.groups[0]), let mo = Int(m.groups[1]), let d = Int(m.groups[2]) {
            day = makeDate(year: y, month: mo, day: d)
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, in: text),
           let d = Int(m.groups[0]), let mo = Int(m.groups[1]) {
            // Indonesian convention: day/month[/year]
            var y = m.groups[2].isEmpty ? nil : Int(m.groups[2])
            if let yy = y, yy < 100 { y = 2000 + yy }
            day = resolveDayMonth(day: d, month: mo, year: y)
            if day != nil { fragments.append(m.whole) }
        }
        if day == nil {
            let monthAlternation = Self.months.flatMap(\.names).sorted { $0.count > $1.count }.joined(separator: "|")
            // "12 Desember 2026", "tanggal 12 des"
            if let m = firstMatch(#"\b(?:tanggal\s+|tgl\.?\s+)?(\d{1,2})\s+("# + monthAlternation + #")\.?(?:\s+(\d{4}))?\b"#, in: text),
               let d = Int(m.groups[0]), let mo = monthNumber(m.groups[1]) {
                day = resolveDayMonth(day: d, month: mo, year: Int(m.groups[2]))
                if day != nil { fragments.append(m.whole) }
            } else if let m = firstMatch(#"\b("# + monthAlternation + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?\b"#, in: text),
                      let mo = monthNumber(m.groups[0]), let d = Int(m.groups[1]) {
                day = resolveDayMonth(day: d, month: mo, year: Int(m.groups[2]))
                if day != nil { fragments.append(m.whole) }
            }
        }
        if day == nil, let m = firstMatch(#"\b(?:tanggal|tgl\.?)\s+(\d{1,2})\b"#, in: text), let d = Int(m.groups[0]) {
            day = resolveDayOfMonth(d)
            if day != nil { fragments.append(m.whole) }
        }
        if day == nil, let m = firstMatch(#"\b(lusa|besok lusa|day after tomorrow)\b"#, in: text) {
            day = offsetDays(2)
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(besok|esok|tomorrow)\b"#, in: text) {
            day = offsetDays(1)
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(kemarin|yesterday)\b"#, in: text) {
            day = offsetDays(-1)
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(hari ini|today|tonight|malam ini|pagi ini|siang ini|sore ini|this morning|this afternoon|this evening)\b"#, in: text) {
            day = offsetDays(0)
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(?:dalam|in|within)\s+(\d+|[a-z]+)\s+(hari|days?|minggu|pekan|weeks?|bulan|months?)\b"#, in: text)
            ?? firstMatch(#"\b(\d+|[a-z]+)\s+(hari|minggu|pekan|bulan)\s+lagi\b"#, in: text)
            ?? firstMatch(#"\b(\d+|[a-z]+)\s+(days?|weeks?|months?)\s+from now\b"#, in: text),
            let n = Int(m.groups[0]) ?? Self.numberWords[m.groups[0]] {
            let unit = m.groups[1]
            if unit.hasPrefix("hari") || unit.hasPrefix("day") {
                day = offsetDays(n)
            } else if unit.hasPrefix("minggu") || unit.hasPrefix("pekan") || unit.hasPrefix("week") {
                day = offsetDays(7 * n)
            } else {
                day = calendar.date(byAdding: .month, value: n, to: calendar.startOfDay(for: now))
            }
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(akhir\s+(?:minggu|pekan)(?:\s+ini)?|weekend|this weekend|end of (?:the |this )?week)\b"#, in: text) {
            let (s, e) = weekendRange()
            day = s
            rangeEnd = e
            precision = precision == .relativeToEvent ? precision : .range
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(akhir\s+bulan(?:\s+ini)?|end of (?:the |this )?month)\b"#, in: text) {
            let month = calendar.monthInterval(for: now)
            day = calendar.startOfDay(for: month.end.addingTimeInterval(-1))
            approximate = true
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(minggu depan|pekan depan|next week)\b"#, in: text) {
            let next = calendar.date(byAdding: .weekOfYear, value: 1, to: now) ?? now
            let w = calendar.weekInterval(for: next)
            day = w.start
            rangeEnd = calendar.endOfDay(for: w.end.addingTimeInterval(-1))
            precision = precision == .relativeToEvent ? precision : .range
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(minggu ini|pekan ini|this week)\b"#, in: text) {
            let w = calendar.weekInterval(for: now)
            day = calendar.startOfDay(for: now)
            rangeEnd = calendar.endOfDay(for: w.end.addingTimeInterval(-1))
            precision = precision == .relativeToEvent ? precision : .range
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(bulan depan|next month)\b"#, in: text) {
            let next = calendar.date(byAdding: .month, value: 1, to: now) ?? now
            let mi = calendar.monthInterval(for: next)
            day = mi.start
            rangeEnd = calendar.endOfDay(for: mi.end.addingTimeInterval(-1))
            precision = precision == .relativeToEvent ? precision : .month
            fragments.append(m.whole)
        }
        if day == nil, let m = firstMatch(#"\b(bulan ini|this month)\b"#, in: text) {
            let mi = calendar.monthInterval(for: now)
            day = calendar.startOfDay(for: now)
            rangeEnd = calendar.endOfDay(for: mi.end.addingTimeInterval(-1))
            precision = precision == .relativeToEvent ? precision : .month
            fragments.append(m.whole)
        }
        if day == nil, let (date, fragment) = parseWeekday(in: text) {
            day = date
            fragments.append(fragment)
        }

        // --- Time of day ---
        var hasTime = false
        if let (h, mi, fragment) = parseTime(in: text) {
            hasTime = true
            fragments.append(fragment)
            let base: Date
            if let d = day {
                base = d
            } else {
                // Time without a day: today if still ahead, otherwise tomorrow.
                let todayAt = setTime(calendar.startOfDay(for: now), hour: h, minute: mi)
                base = (todayAt ?? now) > now ? calendar.startOfDay(for: now) : offsetDays(1)
            }
            day = setTime(calendar.startOfDay(for: base), hour: h, minute: mi)
            if precision == .day { precision = .exactTime }
        } else if day != nil, firstMatch(#"\b(pagi|siang|sore|malam|morning|afternoon|evening|tonight)\b"#, in: text) != nil {
            approximate = approximate || false // part of day alone keeps day precision; time stays unset
        }

        if day == nil && anchor == nil { return nil }
        if precision == .relativeToEvent { approximate = true }

        return DateExpression(
            date: day,
            rangeEnd: rangeEnd,
            hasTime: hasTime,
            isDeadline: isDeadline,
            precision: precision,
            isApproximate: approximate,
            anchorEvent: anchor,
            matchedFragments: fragments.map { $0.trimmed }.filter { !$0.isEmpty }
        )
    }

    /// Removes recognised temporal phrases and deadline markers from a text (for clean task titles).
    public func stripTemporalPhrases(from text: String, expression: DateExpression) -> String {
        var result = " " + text + " "
        for fragment in expression.matchedFragments.sorted(by: { $0.count > $1.count }) {
            if let range = result.range(of: fragment, options: [.caseInsensitive, .diacriticInsensitive]) {
                result.replaceSubrange(range, with: " ")
            }
        }
        let markers = #"\b(sebelum|paling lambat|selambat-lambatnya|maksimal|batas waktu|deadline|tenggat|jatuh tempo|by|before|due|no later than|pada|on|at|pukul|jam|hari|nanti|tanggal)\s*$"#
        var cleaned = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
        while let r = cleaned.range(of: markers, options: [.regularExpression, .caseInsensitive]) {
            cleaned.removeSubrange(r)
            cleaned = cleaned.trimmed
        }
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-"))
    }

    // MARK: Helpers

    private func parseWeekday(in text: String) -> (Date, String)? {
        for entry in Self.weekdays {
            for name in entry.names where name.count > 3 || name == "sat" || name == "sun" || name == "mon" || name == "fri" {
                // "minggu" alone is ambiguous (week vs Sunday): require "hari minggu" or "minggu ini/depan" handled elsewhere.
                let pattern: String
                if name == "minggu" {
                    pattern = #"\b(hari\s+minggu)(\s+(depan|ini|besok))?\b"#
                } else if name.count <= 3 {
                    pattern = #"\b((?:next|this|coming)\s+)?("# + name + #")\b(?!\w)"#
                } else {
                    pattern = #"\b((?:hari\s+)?(?:next\s+|this\s+|coming\s+)?"# + NSRegularExpression.escapedPattern(for: name) + #")(\s+(depan|ini|besok|mendatang))?\b"#
                }
                guard let m = firstMatch(pattern, in: text) else { continue }
                if name.count <= 3, m.groups[0].isEmpty { continue } // bare "mon"/"sun" too ambiguous
                let whole = m.whole
                let isNext = whole.contains("depan") || whole.contains("next") || whole.contains("mendatang")
                guard let date = resolveWeekday(entry.weekday, nextWeek: isNext) else { continue }
                return (date, whole)
            }
        }
        return nil
    }

    private func parseTime(in text: String) -> (Int, Int, String)? {
        if let m = firstMatch(#"\b(tengah hari|noon)\b"#, in: text) { return (12, 0, m.whole) }
        if let m = firstMatch(#"\b(tengah malam|midnight)\b"#, in: text) { return (0, 0, m.whole) }
        let suffix = #"(?:\s*(pagi|siang|sore|malam|am|pm|a\.m\.|p\.m\.))?"#
        let patterns = [
            #"\b(?:pukul|jam|pkl\.?|at)\s*(\d{1,2})(?:[.:](\d{2}))?"# + suffix,
            #"\b(\d{1,2})[.:](\d{2})"# + suffix + #"(?!\d)"#,
            #"\b(\d{1,2})()\s*(am|pm|a\.m\.|p\.m\.)"#,
        ]
        for p in patterns {
            guard let m = firstMatch(p, in: text), var hour = Int(m.groups[0]) else { continue }
            let minute = Int(m.groups[1]) ?? 0
            let modifier = m.groups[2]
            guard hour <= 24, minute < 60 else { continue }
            switch modifier {
            case "sore", "malam", "pm", "p.m.":
                if hour < 12 { hour += 12 }
            case "siang":
                if hour < 6 { hour += 12 }
            case "am", "a.m.", "pagi":
                if hour == 12 { hour = 0 }
            default: break
            }
            if hour == 24 { hour = 0 }
            return (hour, minute, m.whole)
        }
        return nil
    }

    private func resolveWeekday(_ weekday: Int, nextWeek: Bool) -> Date? {
        let today = calendar.startOfDay(for: now)
        let current = calendar.component(.weekday, from: today)
        var delta = (weekday - current + 7) % 7
        if nextWeek {
            // Occurrence inside the following calendar week.
            let thisWeek = calendar.weekInterval(for: today)
            let nextWeekStart = thisWeek.end
            let startWeekday = calendar.component(.weekday, from: nextWeekStart)
            let offset = (weekday - startWeekday + 7) % 7
            return calendar.date(byAdding: .day, value: offset, to: nextWeekStart)
        }
        if delta < 0 { delta += 7 }
        return calendar.date(byAdding: .day, value: delta, to: today)
    }

    private func weekendRange() -> (Date, Date) {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today)
        if weekday == 1 { return (today, calendar.endOfDay(for: today)) } // Sunday
        let toSaturday = (7 - weekday + 7) % 7
        let sat = calendar.date(byAdding: .day, value: toSaturday, to: today) ?? today
        let sun = calendar.date(byAdding: .day, value: 1, to: sat) ?? sat
        return (sat, calendar.endOfDay(for: sun))
    }

    private func offsetDays(_ n: Int) -> Date {
        calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: now)) ?? now
    }

    private func setTime(_ day: Date, hour: Int, minute: Int) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date? {
        guard (1 ... 12).contains(month), (1 ... 31).contains(day) else { return nil }
        let comps = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: year, month: month, day: day)
        guard let date = calendar.date(from: comps), calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    private func resolveDayMonth(day: Int, month: Int, year: Int?) -> Date? {
        if let y = year { return makeDate(year: y, month: month, day: day) }
        let currentYear = calendar.component(.year, from: now)
        guard let candidate = makeDate(year: currentYear, month: month, day: day) else { return nil }
        // If more than a week in the past, assume next year.
        if candidate < calendar.startOfDay(for: now).addingTimeInterval(-7 * 86_400) {
            return makeDate(year: currentYear + 1, month: month, day: day)
        }
        return candidate
    }

    private func resolveDayOfMonth(_ day: Int) -> Date? {
        let comps = calendar.dateComponents([.year, .month], from: now)
        guard let y = comps.year, let m = comps.month else { return nil }
        if let d = makeDate(year: y, month: m, day: day), d >= calendar.startOfDay(for: now) { return d }
        let next = calendar.date(byAdding: .month, value: 1, to: now) ?? now
        let nc = calendar.dateComponents([.year, .month], from: next)
        return makeDate(year: nc.year ?? y, month: nc.month ?? m, day: day)
    }

    private func monthNumber(_ name: String) -> Int? {
        Self.months.first { $0.names.contains(name) }?.month
    }

    struct Match {
        var whole: String
        var groups: [String]
    }

    func firstMatch(_ pattern: String, in text: String) -> Match? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let r = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var groups: [String] = []
        if r.numberOfRanges > 1 {
            for i in 1 ..< r.numberOfRanges {
                let gr = r.range(at: i)
                groups.append(gr.location == NSNotFound ? "" : ns.substring(with: gr))
            }
        }
        // Pad so callers can index safely.
        while groups.count < 4 { groups.append("") }
        return Match(whole: ns.substring(with: r.range), groups: groups)
    }
}
