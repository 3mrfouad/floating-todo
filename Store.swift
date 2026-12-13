// Store.swift — the app's state. Every change is written to SQLite first and then read back,
// so what you see is always what's in the database.

import Combine
import Foundation

struct TaskSection: Identifiable {
    let id: String
    let title: String?
    var isWarning = false
    let items: [Todo]
}

final class TodoStore: ObservableObject {
    @Published private(set) var todos: [Todo] = []
    @Published private(set) var lists: [TodoList] = []
    /// The current minute. Views that depend on "today" or "overdue" refresh when it changes.
    @Published private(set) var now = Date()
    /// The last deleted task, kept for Undo.
    @Published private(set) var lastDeleted: Todo?
    private var lastDeletedFocus: [(Double, Int)] = []

    let databaseURL: URL
    let backupsURL: URL
    private let db: TodoDB
    private var clock: Timer?

    private static let backupStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init(folder: URL) throws {
        databaseURL = folder.appendingPathComponent("todos.sqlite")
        backupsURL = folder.appendingPathComponent("Backups", isDirectory: true)
        db = try TodoDB(path: databaseURL.path)
        reload()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    /// Moves `now` forward when the minute changes (also call after the Mac wakes).
    func tick() {
        let current = Date()
        if !Calendar.current.isDate(current, equalTo: now, toGranularity: .minute) {
            now = current
        }
    }

    // MARK: Lookups

    func todo(_ id: Int64) -> Todo? {
        todos.first { $0.id == id }
    }

    func list(_ id: Int64?) -> TodoList? {
        guard let wanted = id else { return nil }
        return lists.first { $0.id == wanted }
    }

    var listNames: [Int64: String] {
        Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0.name) })
    }

    var openTodos: [Todo] { todos.filter { !$0.done } }

    var hasCompleted: Bool { todos.contains { $0.done } }

    // MARK: Views

    func overdue() -> [Todo] {
        openTodos.filter { $0.isOverdue(at: now) }.sorted(by: TodoStore.byDue)
    }

    func dueToday() -> [Todo] {
        let today = Dates.startOfDay(now)
        return openTodos.filter { !$0.isOverdue(at: now) && $0.dueDay == today }.sorted(by: TodoStore.byDue)
    }

    func completedToday() -> [Todo] {
        todos.filter { todo in
            guard todo.done, let finished = todo.completedAt else { return false }
            return Calendar.current.isDate(finished, inSameDayAs: now)
        }
        .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    /// Open tasks scheduled after today, grouped by day.
    func upcoming() -> [TaskSection] {
        let tomorrow = Dates.addDays(1, to: Dates.startOfDay(now))
        let future = openTodos.filter { ($0.dueDay ?? .distantPast) >= tomorrow }
        let groups = Dictionary(grouping: future) { $0.dueDay ?? tomorrow }
        return groups.keys.sorted().map { day in
            TaskSection(id: "day-\(day.timeIntervalSince1970)",
                        title: Dates.sectionTitle(day, now: now),
                        items: (groups[day] ?? []).sorted(by: TodoStore.byDue))
        }
    }

    /// Everything scheduled on one day, open tasks first.
    func items(on day: Date) -> [Todo] {
        let target = Dates.startOfDay(day)
        return todos.filter { $0.dueDay == target }.sorted(by: TodoStore.byListOrder)
    }

    /// Number of open tasks per day, for the calendar dots.
    func openCountsByDay() -> [Date: Int] {
        var counts: [Date: Int] = [:]
        for todo in openTodos {
            if let day = todo.dueDay { counts[day, default: 0] += 1 }
        }
        return counts
    }

    /// Open tasks with no date and no list.
    func inbox() -> [Todo] {
        openTodos.filter { $0.dueAt == nil && $0.listID == nil }.sorted { $0.createdAt > $1.createdAt }
    }

    func items(inList id: Int64) -> [Todo] {
        todos.filter { $0.listID == id }.sorted(by: TodoStore.byListOrder)
    }

    func items(tagged tag: String) -> [Todo] {
        todos.filter { $0.tags.contains(tag) }.sorted(by: TodoStore.byListOrder)
    }

    /// Finished tasks grouped by the day they were finished, newest first.
    func doneByDay() -> [TaskSection] {
        let finished = todos.filter { $0.done }
        let groups = Dictionary(grouping: finished) { Dates.startOfDay($0.completedAt ?? $0.createdAt) }
        return groups.keys.sorted(by: >).map { day in
            TaskSection(id: "done-\(day.timeIntervalSince1970)",
                        title: Dates.dayName(day, now: now),
                        items: (groups[day] ?? []).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) })
        }
    }

    /// Tasks whose title, notes or tags contain every word of the query.
    func search(_ query: String) -> [Todo] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return todos.filter { todo in
            let haystack = (todo.title + "\n" + todo.body).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        .sorted(by: TodoStore.byListOrder)
    }

    /// Every tag with its number of open tasks.
    func tagCounts() -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for todo in todos {
            for tag in todo.tags { counts[tag, default: 0] += todo.done ? 0 : 1 }
        }
        return counts.keys.sorted().map { (name: $0, count: counts[$0] ?? 0) }
    }

    var todayCount: Int { overdue().count + dueToday().count }
    var inboxCount: Int { inbox().count }

    func openCount(list id: Int64) -> Int {
        openTodos.filter { $0.listID == id }.count
    }

    /// Scheduled tasks by date (all-day first), then by when they were added.
    static func byDue(_ a: Todo, _ b: Todo) -> Bool {
        let first = a.dueAt ?? .distantFuture
        let second = b.dueAt ?? .distantFuture
        if first != second { return first < second }
        return a.createdAt < b.createdAt
    }

    /// Open before done. Open: scheduled first (soonest first), then newest. Done: most recent first.
    static func byListOrder(_ a: Todo, _ b: Todo) -> Bool {
        if a.done != b.done { return !a.done }
        if a.done { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
        switch (a.dueAt, b.dueAt) {
        case (.some(let x), .some(let y)): return x != y ? x < y : a.createdAt > b.createdAt
        case (.some, .none): return true
        case (.none, .some): return false
        case (.none, .none): return a.createdAt > b.createdAt
        }
    }

    // MARK: Changing tasks

    /// Adds a task from quick-add text. A date in the text wins over `defaultTime`, then `defaultDay`.
    @discardableResult
    func add(_ text: String, defaultDay: Date?, defaultTime: Date? = nil, listID: Int64?) -> Int64? {
        let parsed = QuickAdd.parse(text, now: Date())
        guard !parsed.title.isEmpty else { return nil }
        var due: Date? = parsed.dueAt
        var hasTime = parsed.dueAt != nil && parsed.hasTime
        if due == nil, let time = defaultTime {
            due = time
            hasTime = true
        } else if due == nil, let day = defaultDay {
            due = Dates.startOfDay(day)
            hasTime = false
        }
        var newID: Int64?
        write {
            let id = try db.insertTodo(title: parsed.title, body: "", dueAt: due, hasTime: hasTime,
                                       remind: true, listID: listID)
            try db.setTags(id, Markdown.tags(in: parsed.title))
            newID = id
        }
        return newID
    }

    /// Saves the note text while you type. Updates memory in place instead of reloading everything.
    func saveText(id: Int64, markdown: String) {
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
        let parts = Todo.split(markdown)
        var todo = todos[index]
        guard todo.title != parts.title || todo.body != parts.body else { return }
        let tags = Markdown.tags(in: markdown)
        do {
            try db.updateText(id: id, title: parts.title, body: parts.body)
            if tags != todo.tags { try db.setTags(id, tags) }
            todo.title = parts.title
            todo.body = parts.body
            todo.tags = tags
            todos[index] = todo
        } catch {
            log(error)
        }
    }

    /// Logs a focus session that Floating Timer finished for a task.
    func recordFocus(_ id: Int64, minutes: Int) {
        guard self.todo(id) != nil, minutes > 0 else { return }
        write { try db.addFocusSession(todoID: id, minutes: minutes) }
    }

    func toggle(_ id: Int64) {
        guard let todo = self.todo(id) else { return }
        setDone(id, !todo.done)
    }

    func setDone(_ id: Int64, _ done: Bool) {
        write { try db.setDone(id: id, done: done) }
    }

    func setDue(_ id: Int64, _ due: Date?, hasTime: Bool, remind: Bool) {
        write { try db.setDue(id: id, dueAt: due, hasTime: due != nil && hasTime, remind: remind) }
    }

    /// Moves a task to another day, keeping its time of day if it has one.
    func move(_ id: Int64, toDay day: Date) {
        guard let todo = self.todo(id) else { return }
        if todo.dueHasTime, let old = todo.dueAt {
            setDue(id, Dates.combine(day: day, time: old), hasTime: true, remind: todo.remind)
        } else {
            setDue(id, Dates.startOfDay(day), hasTime: false, remind: todo.remind)
        }
    }

    func setList(_ id: Int64, _ listID: Int64?) {
        write { try db.setList(id: id, listID: listID) }
    }

    func delete(_ id: Int64) {
        guard let todo = self.todo(id) else { return }
        lastDeletedFocus = (try? db.fetchFocusSessions(todoID: id)) ?? []
        write { try db.delete(id: id) }
        lastDeleted = todo
    }

    func undoDelete() {
        guard var todo = lastDeleted else { return }
        lastDeleted = nil
        if let listID = todo.listID, list(listID) == nil {
            todo.listID = nil   // its list was deleted in the meantime
        }
        let focus = lastDeletedFocus
        lastDeletedFocus = []
        write { try db.restore(todo, focus: focus) }
    }

    func dismissUndo(_ id: Int64) {
        if lastDeleted?.id == id { lastDeleted = nil }
    }

    /// Removes a task whose title and notes are both empty (left behind after clearing a note).
    func deleteIfEmpty(_ id: Int64) {
        guard let todo = self.todo(id),
              todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              todo.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        write { try db.delete(id: id) }
    }

    func deleteCompleted() {
        write { try db.deleteCompleted() }
    }

    // MARK: Changing lists

    @discardableResult
    func createList(_ name: String) -> Int64? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var newID: Int64?
        write { newID = try db.insertList(name: trimmed) }
        return newID
    }

    func renameList(_ id: Int64, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        write { try db.renameList(id: id, name: trimmed) }
    }

    func deleteList(_ id: Int64) {
        write { try db.deleteList(id: id) }
    }

    // MARK: Backups and export

    /// Makes today's backup if there isn't one yet and keeps the newest 14.
    func backupIfNeeded() {
        backup(named: "todos-\(TodoStore.backupStamp.string(from: Date())).sqlite", replace: false)
    }

    /// Makes a backup right now, even if one exists for today.
    @discardableResult
    func backupNow() -> Bool {
        backup(named: "todos-\(TodoStore.backupStamp.string(from: Date()))-\(Int(Date().timeIntervalSince1970)).sqlite",
               replace: true)
    }

    @discardableResult
    private func backup(named name: String, replace: Bool) -> Bool {
        let files = FileManager.default
        do {
            try files.createDirectory(at: backupsURL, withIntermediateDirectories: true)
            let target = backupsURL.appendingPathComponent(name)
            if files.fileExists(atPath: target.path) {
                guard replace else { return true }
                try files.removeItem(at: target)
            }
            try db.backup(to: target.path)
            let backups = try files.contentsOfDirectory(at: backupsURL, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("todos-") && $0.pathExtension == "sqlite" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in backups.dropFirst(14) {
                try? files.removeItem(at: old)
            }
            return true
        } catch {
            log(error)
            return false
        }
    }

    /// All tasks as one markdown document, grouped by list.
    func exportMarkdown() -> String {
        var out = "# FloatingTodo\n\nExported \(Date().formatted(date: .long, time: .shortened))\n"
        func section(_ name: String, _ items: [Todo]) {
            guard !items.isEmpty else { return }
            out += "\n## \(name)\n\n"
            for todo in items {
                var line = "- [\(todo.done ? "x" : " ")] \(todo.title)"
                if let due = Dates.exportLabel(todo) { line += " (\(due))" }
                if todo.focusMinutes > 0 { line += " · focused \(Theme.duration(minutes: todo.focusMinutes))" }
                out += line + "\n"
                if !todo.body.isEmpty {
                    let indented = todo.body.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + String($0) }
                    out += indented.joined(separator: "\n") + "\n"
                }
            }
        }
        section("Inbox", todos.filter { !$0.done && $0.listID == nil }.sorted(by: TodoStore.byListOrder))
        for list in lists {
            section(list.name, todos.filter { !$0.done && $0.listID == list.id }.sorted(by: TodoStore.byListOrder))
        }
        section("Completed", todos.filter { $0.done }.sorted(by: TodoStore.byListOrder))
        return out
    }

    // MARK: Plumbing

    private func write(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            log(error)
        }
        reload()
    }

    func reload() {
        do {
            var loaded = try db.fetchTodos()
            var tagsByID: [Int64: [String]] = [:]
            for (todoID, tag) in try db.fetchTags() {
                tagsByID[todoID, default: []].append(tag)
            }
            var focusByID: [Int64: (sessions: Int, minutes: Int)] = [:]
            for (todoID, sessions, minutes) in try db.fetchFocusTotals() {
                focusByID[todoID] = (sessions, minutes)
            }
            for index in loaded.indices {
                let id = loaded[index].id
                loaded[index].tags = (tagsByID[id] ?? []).sorted()
                if let focus = focusByID[id] {
                    loaded[index].focusSessions = focus.sessions
                    loaded[index].focusMinutes = focus.minutes
                }
            }
            todos = loaded
            lists = try db.fetchLists()
        } catch {
            log(error)
        }
    }

    private func log(_ error: Error) {
        NSLog("FloatingTodo: %@", String(describing: error))
    }
}
