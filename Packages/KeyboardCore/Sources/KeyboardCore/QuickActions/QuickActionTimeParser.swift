import Foundation

/// Reads spoken days, times and lengths in English and Chinese.
///
/// The model only copies the words. Working out the date here keeps it exact and testable.
public enum QuickActionTimeParser {
    public static let maximumDuration: TimeInterval = 24 * 60 * 60

    public static func isValidDuration(_ seconds: TimeInterval) -> Bool {
        seconds >= 1 && seconds <= maximumDuration
    }

    // MARK: - Lengths

    public static func duration(from phrase: String) -> TimeInterval? {
        durationMatch(in: normalized(phrase))?.seconds
    }

    public static func displayText(forDuration duration: TimeInterval) -> String {
        let total = Int(duration.rounded())
        let parts = [(total / 3600, "hr"), (total % 3600 / 60, "min"), (total % 60, "sec")]
        let text = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
        return text.isEmpty ? "0 sec" : text
    }

    private static let unitPattern =
        #"(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|days?|weeks?|个?小时|个?钟头|分钟|分|秒钟?|天|个?星期|周)"#

    private static func seconds(forUnit unit: String) -> TimeInterval {
        if unit.hasPrefix("h") || unit.contains("小时") || unit.contains("钟头") { return 3600 }
        if unit.hasPrefix("m") || unit.hasPrefix("分") { return 60 }
        if unit.hasPrefix("d") || unit == "天" { return 86_400 }
        if unit.hasPrefix("w") || unit.contains("星期") || unit == "周" { return 604_800 }
        return 1
    }

    private static func durationMatch(
        in text: String,
        allowsClock: Bool = true
    ) -> (seconds: TimeInterval, range: Range<String.Index>)? {
        if allowsClock, let match = text.firstMatch(of: /\b(\d{1,2}):(\d{2})(?::(\d{2}))?\b/) {
            let first = Double(match.1) ?? 0, second = Double(match.2) ?? 0
            let value = match.3.map { first * 3600 + second * 60 + (Double($0) ?? 0) } ?? first * 60 + second
            return value > 0 ? (value, match.range) : nil
        }
        // “an hour and a half”, “one and a half hours”, “1个半小时”, “20 min 30 sec”
        let pattern = #"(?:(\d+(?:\.\d+)?)|(half(?: an?)?|半))( and a half|个半)?\s*-?\s*"#
            + unitPattern + #"(半)?(?![a-z])( and a half)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let source = text as NSString
        var total: TimeInterval = 0
        var covered: NSRange?
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            if let previous = covered {
                let gap = source.substring(with: NSRange(
                    location: previous.upperBound,
                    length: match.range.location - previous.upperBound
                )).trimmingCharacters(in: .whitespaces)
                guard ["", ",", "and", "零", "又"].contains(gap) else { break }
            }
            func group(_ index: Int) -> String? {
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            }
            guard let unitText = group(4) else { continue }
            let unit = seconds(forUnit: unitText)
            var amount = group(1).flatMap(Double.init) ?? 0.5
            if group(3) != nil || group(5) != nil || group(6) != nil { amount += 0.5 }
            total += amount * unit
            covered = covered.map { NSUnionRange($0, match.range) } ?? match.range
        }
        guard total > 0, let covered, let range = Range(covered, in: text) else { return nil }
        return (total, range)
    }

    // MARK: - Days and times

    public struct Scan: Equatable, Sendable {
        public var due: QuickActionDue
        /// The text without the words that named the time.
        public var remainder: String
    }

    public static func due(from phrase: String, now: Date = Date(), calendar: Calendar = .current) -> QuickActionDue? {
        scan(phrase, now: now, calendar: calendar)?.due
    }

    public static func scan(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> Scan? {
        var rest = normalized(input)

        if let relative = relativeDue(in: &rest, now: now, calendar: calendar) {
            return Scan(due: relative, remainder: tidied(rest))
        }

        let day = takeDay(from: &rest, now: now, calendar: calendar)
        let time = takeTime(from: &rest, allowsBareHour: true)
        guard day != nil || time != nil else { return nil }

        let startOfDay = calendar.startOfDay(for: day?.date ?? now)
        guard let time = time ?? day?.impliedTime else {
            return Scan(due: QuickActionDue(date: startOfDay, hasTime: false), remainder: tidied(rest))
        }

        let isToday = calendar.isDate(startOfDay, inSameDayAs: now)
        func date(hour: Int, on base: Date) -> Date? {
            // “12 at night” is the end of that day.
            let extraDays = hour / 24
            guard let shifted = calendar.date(byAdding: .day, value: extraDays, to: base) else { return nil }
            return calendar.date(bySettingHour: hour % 24, minute: time.minute, second: 0, of: shifted)
        }

        var hour = time.hour
        if time.isAmbiguous {
            // A bare “5” means the next one that makes sense while awake.
            let isEvening = day?.isEvening == true
            if isEvening {
                hour = hour == 12 ? 24 : hour + 12
            } else if isToday {
                let upcoming = [hour % 12, hour % 12 + 12]
                    .filter { date(hour: $0, on: startOfDay).map { $0 > now } ?? false }
                hour = upcoming.first { $0 >= 7 } ?? upcoming.first ?? defaultHour(forAmbiguous: hour)
            } else {
                hour = defaultHour(forAmbiguous: hour)
            }
        }
        guard var result = date(hour: hour, on: startOfDay) else { return nil }
        if day == nil, result <= now, let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay),
           let next = date(hour: time.isAmbiguous ? defaultHour(forAmbiguous: time.hour) : time.hour, on: tomorrow) {
            result = next
        }
        return Scan(due: QuickActionDue(date: result, hasTime: true), remainder: tidied(rest))
    }

    private static func defaultHour(forAmbiguous hour: Int) -> Int {
        (1...6).contains(hour) ? hour + 12 : hour
    }

    private struct Day {
        var date: Date
        var impliedTime: Time?
        var isEvening = false
    }

    private struct Time {
        var hour: Int
        var minute: Int
        var isAmbiguous = false
    }

    private static func relativeDue(in text: inout String, now: Date, calendar: Calendar) -> QuickActionDue? {
        guard let match = durationMatch(in: text, allowsClock: false) else { return nil }
        let before = text[..<match.range.lowerBound]
        let after = text[match.range.upperBound...]
        var range = match.range
        if let prefix = before.firstMatch(of: /(?:\bin|\bafter)\s+(?:about\s+)?$/) {
            range = prefix.range.lowerBound..<range.upperBound
        } else if let suffix = after.firstMatch(of: /^\s*(?:from now|later\b|之后|以后|后)/) {
            range = range.lowerBound..<suffix.range.upperBound
        } else {
            return nil
        }
        let wholeDays = match.seconds.truncatingRemainder(dividingBy: 86_400) == 0
        text.replaceSubrange(range, with: " ")
        if wholeDays, let day = calendar.date(byAdding: .day, value: Int(match.seconds / 86_400), to: now) {
            let start = calendar.startOfDay(for: day)
            if let time = takeTime(from: &text, allowsBareHour: true) {
                let hour = time.isAmbiguous ? defaultHour(forAmbiguous: time.hour) : time.hour
                let date = calendar.date(bySettingHour: min(hour, 23), minute: time.minute, second: 0, of: start)
                return date.map { QuickActionDue(date: $0, hasTime: true) }
            }
            return QuickActionDue(date: start, hasTime: false)
        }
        return QuickActionDue(date: now.addingTimeInterval(match.seconds), hasTime: true)
    }

    private static let weekdays: [(pattern: String, weekday: Int)] = [
        ("sun(?:day)?", 1), ("mon(?:day)?", 2), ("tue(?:s(?:day)?)?", 3), ("wed(?:nesday)?", 4),
        ("thu(?:rs?(?:day)?)?", 5), ("fri(?:day)?", 6), ("sat(?:urday)?", 7),
    ]

    private static let months = [
        "jan(?:uary)?", "feb(?:ruary)?", "mar(?:ch)?", "apr(?:il)?", "may", "june?", "july?", "aug(?:ust)?",
        "sep(?:t(?:ember)?)?", "oct(?:ober)?", "nov(?:ember)?", "dec(?:ember)?",
    ]

    private static func takeDay(from text: inout String, now: Date, calendar: Calendar) -> Day? {
        func offset(_ days: Int) -> Date {
            calendar.date(byAdding: .day, value: days, to: now) ?? now
        }
        let eveningTime = Time(hour: 20, minute: 0)
        let named: [(String, Day)] = [
            (#"\b(?:the )?day after tomorrow\b|大后天"#, Day(date: offset(2))),
            (#"后天"#, Day(date: offset(2))),
            (#"\btomorrow (?:night|evening)\b|明晚|明天晚上"#, Day(date: offset(1), impliedTime: eveningTime, isEvening: true)),
            (#"\btomorrow\b|明天|明日"#, Day(date: offset(1))),
            (#"\btonight\b|\bthis evening\b|今晚|今天晚上"#, Day(date: now, impliedTime: eveningTime, isEvening: true)),
            (#"\btoday\b|今天"#, Day(date: now)),
        ]
        for (pattern, day) in named {
            if let taken = take(pattern, from: &text) {
                return taken[0] == "大后天" ? Day(date: offset(3)) : day
            }
        }

        let currentWeekday = calendar.component(.weekday, from: now)
        for (pattern, weekday) in weekdays {
            // Bare abbreviations such as “sat” and “sun” are too easily ordinary words.
            let full = pattern.replacingOccurrences(of: ")?", with: ")")
            let anchored = #"\b(?:on |by |this |next |coming )+"# + pattern + #"\b|\b"# + full + #"\b"#
            guard let taken = take(anchored, from: &text) else { continue }
            var days = (weekday - currentWeekday + 7) % 7
            if days == 0 { days = 7 }
            if taken[0].contains("next "), days < 7, isSameWeek(offset(days), now, calendar) { days += 7 }
            return Day(date: offset(days))
        }
        if let taken = take(#"(下个?|这个?)?(?:周|星期|礼拜)([一二三四五六日天1-7])"#, from: &text) {
            let digits: [Character: Int] = [
                "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1,
                "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 1,
            ]
            if let character = taken[2].first, let weekday = digits[character] {
                // Chinese weeks start on Monday.
                let todayIndex = (currentWeekday + 5) % 7, targetIndex = (weekday + 5) % 7
                var days = targetIndex - todayIndex
                if taken[1].hasPrefix("下") {
                    days += 7
                } else if days <= 0 {
                    days += 7
                }
                return Day(date: offset(days))
            }
        }
        if take(#"\bnext week\b|下周|下星期"#, from: &text) != nil { return Day(date: offset(7)) }

        let year = calendar.component(.year, from: now)
        func calendarDay(month: Int, day: Int) -> Day? {
            guard (1...12).contains(month), (1...31).contains(day) else { return nil }
            for candidateYear in [year, year + 1] {
                let components = DateComponents(year: candidateYear, month: month, day: day)
                if let date = calendar.date(from: components), calendar.component(.month, from: date) == month,
                   date >= calendar.startOfDay(for: now) {
                    return Day(date: date)
                }
            }
            return nil
        }
        if let taken = take(#"(\d{1,2})月(\d{1,2})[日号]?"#, from: &text),
           let month = Int(taken[1]), let day = Int(taken[2]) {
            return calendarDay(month: month, day: day)
        }
        for (index, month) in months.enumerated() {
            if let taken = take(#"\b(?:on |by )?"# + month + #"\.? (?:the )?(\d{1,2})(?:st|nd|rd|th)?\b(?!:)"#, from: &text)
                ?? take(#"\b(?:on |by )?(?:the )?(\d{1,2})(?:st|nd|rd|th)?(?: of)? "# + month + #"\b"#, from: &text),
                let day = Int(taken[1]) {
                return calendarDay(month: index + 1, day: day)
            }
        }
        if let taken = take(#"\b(?:on |by )?the (\d{1,2})(?:st|nd|rd|th)\b|(\d{1,2})号"#, from: &text),
           let day = Int(taken[1].isEmpty ? taken[2] : taken[1]) {
            let month = calendar.component(.month, from: now)
            let isPast = day < calendar.component(.day, from: now)
            return calendarDay(month: isPast ? month % 12 + 1 : month, day: day)
        }
        return nil
    }

    private static func isSameWeek(_ first: Date, _ second: Date, _ calendar: Calendar) -> Bool {
        calendar.isDate(first, equalTo: second, toGranularity: .weekOfYear)
    }

    private static func takeTime(from text: inout String, allowsBareHour: Bool) -> Time? {
        let chinese = #"(凌晨|早上|上午|中午|下午|傍晚|晚上)?(\d{1,2})(?:点钟?|时)(?:(半)|(一刻|三刻)|(\d{1,2})分?)?"#
        if let taken = take(chinese, from: &text), var hour = Int(taken[2]), hour <= 24 {
            let minute = taken[3].isEmpty ? (Int(taken[5]) ?? (taken[4] == "一刻" ? 15 : taken[4] == "三刻" ? 45 : 0)) : 30
            guard minute < 60 else { return nil }
            switch taken[1] {
            case "下午", "傍晚", "晚上":
                if hour < 12 { hour += 12 } else if hour == 12, taken[1] == "晚上" { hour = 24 }
            case "中午":
                if hour < 3 { hour += 12 }
            case "":
                return Time(hour: hour, minute: minute, isAmbiguous: (1...12).contains(hour))
            default:
                if hour == 12 { hour = 0 }
            }
            return Time(hour: hour, minute: minute)
        }
        if let taken = take(#"\b(?:at |by |around )*(\d{1,2})(?:[:.](\d{2}))? ?([ap])\.? ?m\b\.?"#, from: &text),
           var hour = Int(taken[1]), (1...12).contains(hour) {
            hour = hour % 12 + (taken[3] == "p" ? 12 : 0)
            return validTime(hour, Int(taken[2]) ?? 0)
        }
        let partOfDay = #"(?: (?:in the |at )(morning|afternoon|evening|night))"#
        if let taken = take(#"\b(?:at |by |around )*(\d{1,2})(?::(\d{2}))?(?: o'?clock)?"# + partOfDay, from: &text),
           var hour = Int(taken[1]), (1...12).contains(hour) {
            let isLate = taken[3] != "morning"
            if taken[3] == "night", hour == 12 { hour = 24 } else { hour = hour % 12 + (isLate ? 12 : 0) }
            return validTime(hour, Int(taken[2]) ?? 0)
        }
        if let taken = take(#"\b(?:at |by |around )*(\d{1,2}):(\d{2})\b"#, from: &text),
           let hour = Int(taken[1]), let minute = Int(taken[2]), hour < 24, minute < 60 {
            let isTwentyFourHour = hour > 12 || hour == 0 || taken[1].hasPrefix("0")
            return Time(hour: hour, minute: minute, isAmbiguous: !isTwentyFourHour)
        }
        if take(#"\b(?:at |by |around )*(?:noon|midday|lunchtime)\b|中午"#, from: &text) != nil {
            return Time(hour: 12, minute: 0)
        }
        if take(#"\b(?:at |by |around )*midnight\b|半夜|午夜"#, from: &text) != nil {
            return Time(hour: 24, minute: 0)
        }
        if allowsBareHour,
           let taken = take(#"\b(?:at|by|around) (\d{1,2})(?: o'?clock)?\b(?! ?(?:%|percent|minutes?|people))|\b(\d{1,2}) o'?clock\b"#, from: &text),
           let hour = Int(taken[1].isEmpty ? taken[2] : taken[1]), (0...23).contains(hour) {
            return Time(hour: hour, minute: 0, isAmbiguous: (1...12).contains(hour))
        }
        let parts: [(String, Int)] = [
            (#"\b(?:in the |this )?morning\b|早上|上午"#, 9),
            (#"\b(?:in the |this )?afternoon\b|下午"#, 15),
            (#"\b(?:in the |at )(?:evening|night)\b|晚上|傍晚"#, 20),
        ]
        for (pattern, hour) in parts where take(pattern, from: &text) != nil {
            return Time(hour: hour, minute: 0)
        }
        return nil
    }

    private static func validTime(_ hour: Int, _ minute: Int) -> Time? {
        minute < 60 ? Time(hour: hour, minute: minute) : nil
    }

    /// Removes the first match and returns its groups, with absent groups as empty strings.
    private static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        let groups = (0..<match.numberOfRanges).map { index -> String in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : source.substring(with: range).lowercased()
        }
        text = source.replacingCharacters(in: match.range, with: " ")
        return groups
    }

    private static func tidied(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let dangling = #"(?:[\s,，。.]|\b(?:at|on|by|in|for)\b)+$"#
        result = result.replacingOccurrences(of: dangling, with: "", options: [.regularExpression, .caseInsensitive])
        result = result.replacingOccurrences(of: #"^[\s,，。.]+"#, with: "", options: .regularExpression)
        return result
    }

    // MARK: - Number words

    private static let units = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let countableUnit = #"(?=(?:\s|-)*(?:and a half )?(?:hours?|hrs?|minutes?|mins?|seconds?|secs?|days?|weeks?|o'?clock|[ap]\.?m\b|thirty|fifteen|forty|$))"#

    /// Turns spelled-out numbers that count time into digits. Other words keep their case and place.
    static func normalized(_ input: String) -> String {
        var text = input.replacingOccurrences(of: "’", with: "'")
        func replace(_ pattern: String, _ transform: ([String]) -> String?) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            for match in regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).reversed() {
                let source = text as NSString
                let groups = (0..<match.numberOfRanges).map { index -> String in
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? "" : source.substring(with: range).lowercased()
                }
                if let replacement = transform(groups) {
                    text = source.replacingCharacters(in: match.range, with: replacement)
                }
            }
        }
        let unitWords = units.joined(separator: "|"), tensWords = tens.joined(separator: "|")
        func value(_ word: String) -> Int? {
            if let index = units.firstIndex(of: word) { return index + 1 }
            return tens.firstIndex(of: word).map { ($0 + 2) * 10 }
        }
        replace(#"\b(half|(?:a )?quarter) (past|to) ("# + unitWords + #"|\d{1,2})\b"#) { groups in
            guard let hour = Int(groups[3]) ?? value(groups[3]), (1...12).contains(hour) else { return nil }
            if groups[2] == "past" { return "\(hour):\(groups[1] == "half" ? "30" : "15")" }
            return groups[1] == "half" ? nil : "\(hour == 1 ? 12 : hour - 1):45"
        }
        // “five thirty” as a clock time.
        replace(#"\b(at|by|around) ("# + unitWords + #") (fifteen|thirty|forty[- ]five)\b(?! ?(?:minutes?|seconds?|hours?))"#) { groups in
            guard let hour = value(groups[2]), hour <= 12 else { return nil }
            let minute = groups[3].hasPrefix("forty") ? 45 : (value(groups[3]) ?? 0)
            return "\(groups[1]) \(hour):\(minute)"
        }
        replace(#"\b("# + tensWords + #")(?:[- ]("# + units.prefix(9).joined(separator: "|") + #"))?\b"# + countableUnit) { groups in
            value(groups[1]).map { String($0 + (value(groups[2]) ?? 0)) }
        }
        replace(#"\b("# + unitWords + #")\b"# + countableUnit) { groups in value(groups[1]).map(String.init) }
        replace(#"\b(at|by|around) ("# + unitWords + #")\b"#) { groups in value(groups[2]).map { "\(groups[1]) \($0)" } }
        replace(#"\ba couple(?: of)? (?=(?:hours|minutes|days|weeks))"#) { _ in "2 " }
        replace(#"(?<!half )\ban? (?=(?:hour|minute|second|day|week)\b)"#) { _ in "1 " }
        replace(#"\ba quarter of 1 hour\b|\ba quarter hour\b"#) { _ in "15 minutes" }

        replace(#"([零一二两三四五六七八九十]+)(?=(?:个?半?(?:小时|钟头|星期)|分|秒|天|点|月|号|日|周))"#) { groups in
            // “星期三天” style overlaps are rare; weekday words are matched after a prefix, not before a unit.
            chineseNumber(groups[1]).map(String.init)
        }
        replace(#"(?<=\d点)([零一二三四五六七八九十]+)"#) { groups in chineseNumber(groups[1]).map(String.init) }
        return text
    }

    static func chineseNumber(_ text: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
        ]
        let characters = Array(text)
        guard !characters.isEmpty else { return nil }
        if let ten = characters.firstIndex(of: "十") {
            guard characters.count <= 3, ten <= 1 else { return nil }
            let high = ten == 0 ? 1 : digits[characters[0]]
            let low = ten == characters.count - 1 ? 0 : digits[characters[ten + 1]]
            guard let high, let low else { return nil }
            return high * 10 + low
        }
        return characters.reduce(Optional(0)) { value, character in
            guard let value, let digit = digits[character] else { return nil }
            return value * 10 + digit
        }
    }
}
