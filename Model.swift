// Model.swift — tasks, lists, dates, quick-add parsing and markdown helpers.

import Foundation

struct Todo: Identifiable, Equatable {
    let id: Int64
    var title: String
    var body: String
    var done: Bool
    var createdAt: Date
    var completedAt: Date?
    var dueAt: Date?
    var dueHasTime: Bool
    var remind: Bool
    var listID: Int64?
    var tags: [String] = []
    /// Finished focus sessions (from Floating Timer) and their total minutes.
    var focusSessions = 0
    var focusMinutes = 0

    /// The whole note as markdown. The first line is the title.
    var markdown: String { body.isEmpty ? title : title + "\n" + body }

    var displayTitle: String {
        let plain = Markdown.plainText(title)
        return plain.isEmpty ? "Untitled" : plain
    }

    /// First non-empty line of the notes, without markdown symbols.
    var preview: String {
        for line in body.split(separator: "\n", omittingEmptySubsequences: true) {
            let plain = Markdown.plainText(String(line))
            if !plain.isEmpty { return plain }
        }
        return ""
    }

    var hasReminder: Bool { remind && dueHasTime && dueAt != nil }

    /// The calendar day the task is scheduled for.
    var dueDay: Date? {
        guard let due = dueAt else { return nil }
        return Calendar.current.startOfDay(for: due)
    }

    func isOverdue(at now: Date) -> Bool {
        guard !done, let due = dueAt else { return false }
        if dueHasTime { return due < now }
        return due < Calendar.current.startOfDay(for: now)
    }

    /// Splits markdown into the title (first line) and the notes (everything after it).
    static func split(_ markdown: String) -> (title: String, body: String) {
        let parts = markdown.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let title = parts.first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let body = parts.count > 1 ? String(parts[1]) : ""
        return (title, body)
    }
}

struct TodoList: Identifiable, Equatable {
    let id: Int64
    var name: String
}

// MARK: - Dates

enum Dates {
    static func startOfDay(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    static func addDays(_ days: Int, to date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The seven days of the week that contains `day`, starting on the user's first weekday.
    static func week(containing day: Date) -> [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: start)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
        return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: first) ?? first }
    }

    static func firstOfMonth(_ date: Date) -> Date {
        let parts = Calendar.current.dateComponents([.year, .month], from: date)
        return Calendar.current.date(from: parts) ?? startOfDay(date)
    }

    static func addMonths(_ months: Int, to date: Date) -> Date {
        Calendar.current.date(byAdding: .month, value: months, to: date) ?? date
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Keeps the time of day of `time` but moves it to `day`.
    static func combine(day: Date, time: Date) -> Date {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0,
                             of: calendar.startOfDay(for: day)) ?? day
    }

    /// "Today", "Tomorrow", "Yesterday", a weekday within the coming week, otherwise "Mon, Dec 14".
    static func dayName(_ day: Date, now: Date) -> String {
        let calendar = Calendar.current
        let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: day)).day ?? 0
        switch diff {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return day.formatted(.dateTime.weekday(.wide))
        default:
            let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
            return sameYear
                ? day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                : day.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }

    /// Section title for a day, e.g. "Tomorrow" or "Wednesday · Dec 9".
    static func sectionTitle(_ day: Date, now: Date) -> String {
        let name = dayName(day, now: now)
        let diff = Calendar.current.dateComponents([.day], from: startOfDay(now), to: startOfDay(day)).day ?? 0
        if (2...6).contains(diff) {
            return name + " · " + day.formatted(.dateTime.month(.abbreviated).day())
        }
        return name
    }

    /// Short label for a task's schedule, e.g. "Today 3:00 PM" or "Fri".
    static func dueLabel(_ todo: Todo, now: Date) -> String? {
        guard let due = todo.dueAt else { return nil }
        let day = dayName(due, now: now)
        return todo.dueHasTime ? day + " " + time(due) : day
    }

    /// Full label used in exports, e.g. "Dec 8, 2026 at 3:00 PM".
    static func exportLabel(_ todo: Todo) -> String? {
        guard let due = todo.dueAt else { return nil }
        return todo.dueHasTime
            ? due.formatted(date: .abbreviated, time: .shortened)
            : due.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Quick add

/// Reads a date out of what you type, e.g. "Call Sam tomorrow 3pm" or "Pay rent fri".
struct QuickAdd: Equatable {
    var title: String
    var dueAt: Date?
    var hasTime: Bool

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    private static let timeWords = try? NSRegularExpression(
        pattern: #"\b\d{1,2}(:\d{2})?\s?(am|pm|a\.m\.|p\.m\.)|\b\d{1,2}:\d{2}\b|\b(noon|midnight|morning|afternoon|evening|tonight)\b"#,
        options: [.caseInsensitive])
    private static let dayWords = try? NSRegularExpression(
        pattern: #"\b(today|tonight|tomorrow|mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|next|this|week|month)|\d{1,2}/\d{1,2}"#,
        options: [.caseInsensitive])

    static func parse(_ text: String, now: Date = Date()) -> QuickAdd {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = QuickAdd(title: trimmed, dueAt: nil, hasTime: false)
        let ns = trimmed as NSString
        guard let detector = QuickAdd.detector,
              let match = detector.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: ns.length)),
              var date = match.date else {
            return plain
        }
        let phrase = ns.substring(with: match.range)
        let phraseRange = NSRange(location: 0, length: (phrase as NSString).length)
        let hasTime = QuickAdd.timeWords?.firstMatch(in: phrase, options: [], range: phraseRange) != nil
        let hasDay = QuickAdd.dayWords?.firstMatch(in: phrase, options: [], range: phraseRange) != nil
        let calendar = Calendar.current

        // "5pm" on its own means the next 5 pm.
        if hasTime, !hasDay, date < now {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        let due = hasTime ? date : calendar.startOfDay(for: date)

        // Dates far in the past or future are usually just numbers in the title ("Read 1984").
        let earliest = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        let latest = calendar.date(byAdding: .year, value: 5, to: now) ?? now
        guard due >= earliest, due <= latest else { return plain }

        var title = ns.replacingCharacters(in: match.range, with: " ")
        title = title.replacingOccurrences(of: #"\s+(at|on|by|due)\s*$"#, with: "",
                                           options: [.regularExpression, .caseInsensitive])
        title = title.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        title = title.trimmingCharacters(in: .whitespaces)
        return QuickAdd(title: title.isEmpty ? trimmed : title, dueAt: due, hasTime: hasTime)
    }
}

// MARK: - Markdown helpers

enum Markdown {
    private static let prefixPattern = try? NSRegularExpression(
        pattern: #"^\s*(#{1,6}\s+|>+\s?|[-*+]\s+\[[ xX]\]\s+|[-*+]\s+|\d+[.)]\s+)"#)
    private static let linkPattern = try? NSRegularExpression(pattern: #"\[([^\]]*)\]\([^)]*\)"#)
    private static let markPattern = try? NSRegularExpression(pattern: #"\*\*|__|~~|`"#)
    private static let tagPattern = try? NSRegularExpression(pattern: #"(?<![\w#&/])#([A-Za-z][\w-]*)"#)

    /// A line of markdown as plain text: no list markers, heading marks, links or emphasis symbols.
    static func plainText(_ line: String) -> String {
        var text = replace(prefixPattern, in: line, with: "")
        text = replace(linkPattern, in: text, with: "$1")
        text = replace(markPattern, in: text, with: "")
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// The #tags in a text, lowercased and sorted.
    static func tags(in text: String) -> [String] {
        guard let pattern = Markdown.tagPattern else { return [] }
        let ns = text as NSString
        var found = Set<String>()
        for match in pattern.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            found.insert(ns.substring(with: match.range(at: 1)).lowercased())
        }
        return found.sorted()
    }

    private static func replace(_ pattern: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let pattern else { return text }
        return pattern.stringByReplacingMatches(in: text, options: [],
                                                range: NSRange(location: 0, length: (text as NSString).length),
                                                withTemplate: template)
    }
}
