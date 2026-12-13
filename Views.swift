// Views.swift — the panel: header, quick add, search, task cards, lists and tags, and the tab bar.
// The Calendar tab is in Calendar.swift; colors, chips and buttons are in Theme.swift.

import SwiftUI

enum Tab: Int, CaseIterable, Identifiable {
    case today, upcoming, calendar, inbox, lists, done

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .upcoming: return "Upcoming"
        case .calendar: return "Calendar"
        case .inbox: return "Inbox"
        case .lists: return "Lists"
        case .done: return "Done"
        }
    }

    var icon: String {
        switch self {
        case .today: return "star"
        case .upcoming: return "calendar.badge.clock"
        case .calendar: return "calendar"
        case .inbox: return "tray"
        case .lists: return "list.bullet"
        case .done: return "checkmark.circle"
        }
    }
}

/// What the panel is showing. Shared with the app delegate (shortcuts, notifications).
final class PanelState: ObservableObject {
    @Published var tab: Tab = .today
    @Published var openTaskID: Int64?
    @Published var searching = false
    @Published var query = ""
    @Published var selectedDay = Dates.startOfDay(Date())
    /// An hour picked on the calendar timeline: the next task added there gets that time.
    @Published var draftTime: Date?
    @Published var openListID: Int64?
    @Published var openTag: String?
    /// Bump to put the cursor in the quick-add (or search) field.
    @Published var focusRequest = 0
    /// Set by the app: starts a focus session on a task in Floating Timer.
    var focusHandler: ((Todo) -> Void)?

    func select(_ newTab: Tab) {
        if newTab == .lists, tab == .lists {
            openListID = nil   // tapping Lists again goes back to all lists
            openTag = nil
        }
        tab = newTab
        searching = false
        query = ""
        draftTime = nil
    }

    /// Shows a day on the Calendar tab.
    func showDay(_ day: Date) {
        selectedDay = Dates.startOfDay(day)
        draftTime = nil
    }

    func startFocus(_ todo: Todo) {
        focusHandler?(todo)
    }
}

// MARK: - Root

struct PanelView: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState

    init(store: TodoStore, state: PanelState) {
        _store = ObservedObject(wrappedValue: store)
        _state = ObservedObject(wrappedValue: state)
    }

    var body: some View {
        Group {
            if let id = state.openTaskID, let todo = store.todo(id) {
                TaskEditorScreen(todo: todo, store: store, state: state)
                    .id(id)
            } else {
                MainScreen(store: store, state: state)
            }
        }
        .frame(minWidth: 300, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
        .tint(Theme.accent)
    }
}


struct MainScreen: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    init(store: TodoStore, state: PanelState) {
        _store = ObservedObject(wrappedValue: store)
        _state = ObservedObject(wrappedValue: state)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsInput {
                inputBar
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { UndoToast(store: store) }
            TabBar(state: state, todayCount: store.todayCount, inboxCount: store.inboxCount,
                   hasOverdue: !store.overdue().isEmpty)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
        }
        .onAppear { focusField() }
        .onChange(of: state.focusRequest) { focusField() }
    }

    private func focusField() {
        DispatchQueue.main.async { fieldFocused = true }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if isInsideList {
                    CircleIconButton(icon: "chevron.left", help: "All lists") {
                        state.openListID = nil
                        state.openTag = nil
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Theme.rounded(isCalendar ? 17 : 20, .bold))
                        .foregroundStyle(Theme.gradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let text = subtitle {
                        Text(text)
                            .font(Theme.rounded(11, .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if isCalendar {
                    WeekNavButtons(store: store, state: state)
                }
                if state.tab == .lists, !isInsideList, !state.searching {
                    CircleIconButton(icon: "plus", help: "New list") { newList() }
                }
                CircleIconButton(icon: state.searching ? "xmark" : "magnifyingglass",
                                 help: state.searching ? "Close search (Esc)" : "Search (⌘F)") {
                    toggleSearch()
                }
            }
            if let progress = todayProgress {
                ProgressBar(value: progress)
            }
            if isCalendar {
                WeekStrip(days: Dates.week(containing: state.selectedDay), selected: state.selectedDay,
                          today: Dates.startOfDay(store.now), counts: store.openCountsByDay()) { day in
                    state.showDay(day)
                }
                .padding(.horizontal, -6)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    private var isInsideList: Bool {
        state.tab == .lists && !state.searching && (state.openListID != nil || state.openTag != nil)
    }

    private var isCalendar: Bool {
        state.tab == .calendar && !state.searching
    }

    private var title: String {
        if state.searching { return "Search" }
        switch state.tab {
        case .calendar:
            return CalendarNav.title(for: state.selectedDay)
        case .lists:
            if let id = state.openListID, let list = store.list(id) { return list.name }
            if let tag = state.openTag { return "#" + tag }
            return Tab.lists.title
        default:
            return state.tab.title
        }
    }

    /// Today so far: tasks finished today, out of everything on today's plate.
    private var todayTally: (done: Int, total: Int) {
        let done = store.completedToday().count
        return (done, done + store.overdue().count + store.dueToday().count)
    }

    private var todayProgress: Double? {
        guard state.tab == .today, !state.searching else { return nil }
        let tally = todayTally
        guard tally.total > 0 else { return nil }
        return Double(tally.done) / Double(tally.total)
    }

    private var subtitle: String? {
        guard !state.searching else { return nil }
        switch state.tab {
        case .today:
            let date = store.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
            let tally = todayTally
            return tally.total > 0 ? date + " · \(tally.done) of \(tally.total) done" : date
        case .upcoming:
            let count = store.upcoming().reduce(0) { $0 + $1.items.count }
            return count > 0 ? "\(count) scheduled" : nil
        case .inbox:
            return "No date, no list"
        case .lists:
            guard let id = state.openListID else { return nil }
            let count = store.openCount(list: id)
            return count > 0 ? "\(count) open" : nil
        case .calendar, .done:
            return nil
        }
    }

    // MARK: Quick add and search

    private var showsInput: Bool {
        if state.searching { return true }
        switch state.tab {
        case .done: return false
        case .lists: return isInsideList
        default: return true
        }
    }

    /// The hour picked on the calendar timeline, if any.
    private var draftTime: Date? {
        isCalendar ? state.draftTime : nil
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if state.searching {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                    TextField("Search titles, notes and #tags", text: $state.query)
                        .textFieldStyle(.plain)
                        .focused($fieldFocused)
                        .onExitCommand { toggleSearch() }
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Theme.gradient))
                    TextField(placeholder, text: $draft)
                        .textFieldStyle(.plain)
                        .focused($fieldFocused)
                        .onSubmit { addTask() }
                        .onExitCommand { cancelDraft() }
                    if let time = draftTime {
                        Button { state.draftTime = nil } label: {
                            Chip(text: Dates.time(time), icon: "clock", tint: Theme.accent, strong: true)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .help("Don't use this time")
                    }
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.cardFill)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(fieldFocused ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: 1)
            }
            if !state.searching, let text = hint {
                Label(text, systemImage: "wand.and.stars")
                    .font(Theme.rounded(11, .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.leading, 8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var placeholder: String {
        switch state.tab {
        case .today: return "Add to Today"
        case .upcoming: return "Add a task, e.g. “Dentist fri 3pm”"
        case .calendar:
            let day = Dates.dayName(state.selectedDay, now: store.now)
            if let time = draftTime { return "Add to " + day + " at " + Dates.time(time) }
            return "Add to " + day
        case .inbox: return "Add to Inbox"
        case .lists:
            if let id = state.openListID, let list = store.list(id) { return "Add to " + list.name }
            if let tag = state.openTag { return "Add with #" + tag }
            return "Add a task"
        case .done: return "Add a task"
        }
    }

    /// What quick add understood, shown under the field before you press Return.
    private var hint: String? {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var parts: [String] = []
        let parsed = QuickAdd.parse(text, now: store.now)
        if let due = parsed.dueAt {
            let day = Dates.dayName(due, now: store.now)
            parts.append(parsed.hasTime ? "\(day) at \(Dates.time(due)), with a reminder" : day)
        } else if let time = draftTime {
            parts.append("\(Dates.dayName(time, now: store.now)) at \(Dates.time(time)), with a reminder")
        }
        let tags = Markdown.tags(in: text)
        if !tags.isEmpty {
            parts.append(tags.map { "#" + $0 }.joined(separator: " "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func addTask() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var input = text
        var day: Date?
        var time: Date?
        var listID: Int64?
        switch state.tab {
        case .today: day = Dates.startOfDay(Date())
        case .upcoming: day = Dates.addDays(1, to: Dates.startOfDay(Date()))
        case .calendar:
            day = state.selectedDay
            time = draftTime
        case .lists:
            listID = state.openListID
            if let tag = state.openTag, !Markdown.tags(in: input).contains(tag) {
                input += " #" + tag
            }
        case .inbox, .done: break
        }
        withAnimation(.easeOut(duration: 0.2)) {
            _ = store.add(input, defaultDay: day, defaultTime: time, listID: listID)
        }
        draft = ""
        state.draftTime = nil
    }

    private func cancelDraft() {
        draft = ""
        state.draftTime = nil
    }

    private func toggleSearch() {
        state.searching.toggle()
        if !state.searching { state.query = "" }
        focusField()
    }

    private func newList() {
        if let name = Dialogs.prompt("New List", "Give the list a name.", "", "Create"),
           let id = store.createList(name) {
            state.openListID = id
            state.openTag = nil
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if state.searching {
            let query = state.query.trimmingCharacters(in: .whitespaces)
            if query.isEmpty {
                EmptyState(text: "Search titles, notes and #tags", icon: "magnifyingglass")
            } else {
                TaskListView(sections: [TaskSection(id: "results", title: nil, items: store.search(query))],
                             store: store, state: state, emptyText: "No matches", emptyIcon: "magnifyingglass")
            }
        } else {
            switch state.tab {
            case .today:
                TaskListView(sections: todaySections, store: store, state: state,
                             emptyText: "Nothing due today", emptyIcon: "star")
            case .upcoming:
                TaskListView(sections: store.upcoming(), store: store, state: state,
                             emptyText: "Nothing scheduled yet.\nType a date when you add a task, e.g. “fri 3pm”.",
                             emptyIcon: "calendar.badge.clock")
            case .calendar:
                DayTimeline(day: state.selectedDay, store: store, state: state)
            case .inbox:
                TaskListView(sections: [TaskSection(id: "inbox", title: nil, items: store.inbox())],
                             store: store, state: state, emptyText: "Inbox is empty", emptyIcon: "tray")
            case .lists:
                ListsScreen(store: store, state: state)
            case .done:
                DoneScreen(store: store, state: state)
            }
        }
    }

    private var todaySections: [TaskSection] {
        let overdue = store.overdue()
        return [
            TaskSection(id: "overdue", title: "Overdue", isWarning: true, items: overdue),
            TaskSection(id: "today", title: overdue.isEmpty ? nil : "Today", items: store.dueToday()),
            TaskSection(id: "completed", title: "Completed today", items: store.completedToday()),
        ]
    }
}

// MARK: - Task cards

struct TaskListView: View {
    let sections: [TaskSection]
    @ObservedObject var store: TodoStore
    let state: PanelState
    let emptyText: String
    let emptyIcon: String
    var showList = true

    var body: some View {
        if sections.allSatisfy({ $0.items.isEmpty }) {
            EmptyState(text: emptyText, icon: emptyIcon)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { section in
                        if !section.items.isEmpty {
                            if let title = section.title {
                                SectionHeader(title: title, count: section.items.count, warning: section.isWarning)
                            }
                            ForEach(section.items) { todo in
                                TaskRow(todo: todo, now: store.now,
                                        listName: showList ? store.list(todo.listID)?.name : nil,
                                        store: store, state: state)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
        }
    }
}

/// One task as a soft card: round checkbox, title, and chips for its date, list and focus time.
/// Hover shows a button that starts a focus session in Floating Timer.
struct TaskRow: View {
    let todo: Todo
    let now: Date
    let listName: String?
    let store: TodoStore
    let state: PanelState
    @State private var hovering = false

    init(todo: Todo, now: Date, listName: String?, store: TodoStore, state: PanelState) {
        self.todo = todo
        self.now = now
        self.listName = listName
        self.store = store
        self.state = state
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { store.toggle(todo.id) }
            } label: {
                checkbox
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(todo.done ? "Mark as not done" : "Complete")

            VStack(alignment: .leading, spacing: 4) {
                Text(todo.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .strikethrough(todo.done)
                    .foregroundStyle(todo.done ? Color.secondary : Color.primary)
                    .lineLimit(3)
                    // A new view when done flips: SwiftUI can keep drawing the old text when only the
                    // strikethrough changes, until something else redraws the row.
                    .id(todo.done)
                if hasDetails {
                    details
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { state.openTaskID = todo.id }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Theme.hoverFill : Theme.cardFill)
        )
        .overlay(alignment: .trailing) {
            if hovering && !todo.done {
                CircleIconButton(icon: "timer", size: 24, filled: true, help: "Focus on this in Floating Timer") {
                    state.startFocus(todo)
                }
                .padding(.trailing, 8)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu { TaskMenu(todo: todo, store: store, state: state) }
    }

    private var checkbox: some View {
        ZStack {
            if todo.done {
                Circle()
                    .fill(Theme.gradient)
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .heavy))
                    .foregroundStyle(Color.white)
            } else {
                Circle()
                    .strokeBorder(todo.isOverdue(at: now) ? Color.red.opacity(0.75) : Color.secondary.opacity(0.6),
                                  lineWidth: 1.4)
            }
        }
        .frame(width: 17, height: 17)
        .contentShape(Circle())
    }

    private var dueLabel: String? { Dates.dueLabel(todo, now: now) }

    /// Overdue (red) or due today (orange).
    private var dueSoon: Bool {
        !todo.done && (todo.isOverdue(at: now) || todo.dueDay == Dates.startOfDay(now))
    }

    private var dueTint: Color {
        if todo.isOverdue(at: now) { return .red }
        return dueSoon ? Theme.accent : .secondary
    }

    private var hasDetails: Bool {
        dueLabel != nil || listName != nil || todo.focusMinutes > 0 || !todo.preview.isEmpty
    }

    private var details: some View {
        HStack(spacing: 4) {
            if let label = dueLabel {
                Chip(text: label, icon: todo.hasReminder ? "bell.fill" : "calendar", tint: dueTint, strong: dueSoon)
            }
            if let name = listName {
                Chip(text: name, icon: "folder.fill")
            }
            if todo.focusMinutes > 0 {
                Chip(text: Theme.duration(minutes: todo.focusMinutes), icon: "timer", tint: Theme.focus)
                    .help("\(todo.focusSessions) focus session\(todo.focusSessions == 1 ? "" : "s")")
            }
            if !todo.preview.isEmpty {
                Text(todo.preview)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 2)
                    .layoutPriority(-1)
            }
        }
    }
}

/// Right-click menu for a task.
struct TaskMenu: View {
    let todo: Todo
    let store: TodoStore
    let state: PanelState

    var body: some View {
        Button("Open") { state.openTaskID = todo.id }
        if !todo.done {
            Button("Focus in Floating Timer") { state.startFocus(todo) }
        }
        Button(todo.done ? "Mark as Not Done" : "Complete") { store.toggle(todo.id) }
        Divider()
        Menu("Schedule") {
            Button("Today") { store.move(todo.id, toDay: Date()) }
            Button("Tomorrow") { store.move(todo.id, toDay: Dates.addDays(1, to: Date())) }
            Button("Next Week") { store.move(todo.id, toDay: Dates.addDays(7, to: Date())) }
            if todo.dueAt != nil {
                Divider()
                Button("Remove Date") { store.setDue(todo.id, nil, hasTime: false, remind: todo.remind) }
            }
        }
        Menu("Move To") {
            Button("No List") { store.setList(todo.id, nil) }
            ForEach(store.lists) { list in
                Button(list.name) { store.setList(todo.id, list.id) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { store.delete(todo.id) }
    }
}

struct SectionHeader: View {
    let title: String
    var count: Int?
    var warning = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .tracking(0.6)
            if let value = count {
                Text("\(value)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill((warning ? Color.red : Color.secondary).opacity(0.12)))
            }
            Spacer()
        }
        .foregroundStyle(warning ? Color.red : Color.secondary)
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

struct EmptyState: View {
    let text: String
    let icon: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.gradient)
                .frame(width: 50, height: 50)
                .background(Circle().fill(Theme.accent.opacity(0.1)))
            Text(text)
                .font(Theme.rounded(12, .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "Deleted … · Undo" for a few seconds after a delete.
struct UndoToast: View {
    @ObservedObject var store: TodoStore

    var body: some View {
        if let deleted = store.lastDeleted {
            HStack(spacing: 10) {
                Text("Deleted “\(deleted.displayTitle)”")
                    .lineLimit(1)
                Spacer(minLength: 6)
                PillButton(title: "Undo", icon: "arrow.uturn.backward") {
                    withAnimation(.easeOut(duration: 0.2)) { store.undoDelete() }
                }
            }
            .font(Theme.rounded(12, .medium))
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.stroke)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
            .padding(10)
            .id(deleted.id)
            .onAppear {
                let id = deleted.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { store.dismissUndo(id) }
            }
        }
    }
}

// MARK: - Tab bar

/// The tabs, in a soft rounded dock; the current one gets an orange capsule.
struct TabBar: View {
    @ObservedObject var state: PanelState
    let todayCount: Int
    let inboxCount: Int
    let hasOverdue: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { tab in
                Button { state.select(tab) } label: {
                    TabLabel(tab: tab, selected: isSelected(tab), badge: badge(for: tab),
                             badgeIsWarning: tab == .today && hasOverdue)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("\(tab.title)  ⌘\(tab.rawValue + 1)")
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Theme.cardFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Theme.stroke)
        }
        .animation(.easeOut(duration: 0.15), value: state.tab)
    }

    private func isSelected(_ tab: Tab) -> Bool {
        state.tab == tab && !state.searching
    }

    private func badge(for tab: Tab) -> String? {
        switch tab {
        case .today: return todayCount > 0 ? "\(todayCount)" : nil
        case .inbox: return inboxCount > 0 ? "\(inboxCount)" : nil
        default: return nil
        }
    }
}

struct TabLabel: View {
    let tab: Tab
    let selected: Bool
    let badge: String?
    let badgeIsWarning: Bool

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tab.icon)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 28, height: 18)
                if let text = badge {
                    Text(text)
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badgeFill))
                        .offset(x: 9, y: -5)
                }
            }
            Text(tab.title)
                .font(.system(size: 9.5, weight: selected ? Font.Weight.bold : Font.Weight.medium, design: .rounded))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .foregroundStyle(selected ? Theme.accent : Color.secondary)
    }

    private var badgeFill: AnyShapeStyle {
        badgeIsWarning ? AnyShapeStyle(Color.red) : AnyShapeStyle(Theme.gradient)
    }
}

// MARK: - Lists and tags

struct ListsScreen: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState

    var body: some View {
        if let id = state.openListID, store.list(id) != nil {
            TaskListView(sections: split(store.items(inList: id)), store: store, state: state,
                         emptyText: "No tasks in this list yet", emptyIcon: "folder", showList: false)
        } else if let tag = state.openTag {
            TaskListView(sections: split(store.items(tagged: tag)), store: store, state: state,
                         emptyText: "No tasks with #" + tag, emptyIcon: "number")
        } else {
            overview
        }
    }

    private func split(_ items: [Todo]) -> [TaskSection] {
        [
            TaskSection(id: "open", title: nil, items: items.filter { !$0.done }),
            TaskSection(id: "completed", title: "Completed", items: items.filter { $0.done }),
        ]
    }

    private var overview: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                SectionHeader(title: "Lists")
                if store.lists.isEmpty {
                    hintText("No lists yet")
                }
                ForEach(store.lists) { list in
                    NavRow(icon: "folder.fill", title: list.name, count: store.openCount(list: list.id)) {
                        state.openListID = list.id
                        state.openTag = nil
                    }
                    .contextMenu {
                        Button("Rename…") { rename(list) }
                        Button("Delete List…", role: .destructive) { delete(list) }
                    }
                }
                PillButton(title: "New List", icon: "plus") { newList() }
                    .padding(.top, 4)

                SectionHeader(title: "Tags")
                let tags = store.tagCounts()
                if tags.isEmpty {
                    hintText("Type #words in a task's title or notes to tag it")
                }
                ForEach(tags, id: \.name) { tag in
                    NavRow(icon: "number", title: tag.name, count: tag.count, tint: .purple) {
                        state.openTag = tag.name
                        state.openListID = nil
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
    }

    private func hintText(_ text: String) -> some View {
        Text(text)
            .font(Theme.rounded(12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
    }

    private func newList() {
        if let name = Dialogs.prompt("New List", "Give the list a name.", "", "Create"),
           let id = store.createList(name) {
            state.openListID = id
        }
    }

    private func rename(_ list: TodoList) {
        if let name = Dialogs.prompt("Rename List", "", list.name, "Rename") {
            store.renameList(list.id, to: name)
        }
    }

    private func delete(_ list: TodoList) {
        let count = store.items(inList: list.id).count
        let message = count == 0
            ? "The list is empty."
            : "Its \(count) task\(count == 1 ? "" : "s") won't be deleted; they just won't be in a list."
        if Dialogs.confirm("Delete “\(list.name)”?", message, "Delete List") {
            store.deleteList(list.id)
        }
    }
}

/// A list or tag in the Lists tab: a card with a tinted icon, the open count and a chevron.
struct NavRow: View {
    let icon: String
    let title: String
    let count: Int
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    init(icon: String, title: String, count: Int, tint: Color = Theme.accent, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.count = count
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.rounded(12, .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering ? Theme.hoverFill : Theme.cardFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}

// MARK: - Done

struct DoneScreen: View {
    @ObservedObject var store: TodoStore
    let state: PanelState

    var body: some View {
        VStack(spacing: 0) {
            TaskListView(sections: store.doneByDay(), store: store, state: state,
                         emptyText: "Finished tasks show up here", emptyIcon: "checkmark.circle")
            if store.hasCompleted {
                HStack {
                    Spacer()
                    Button("Delete All Completed…") {
                        if Dialogs.confirm("Delete all completed tasks?",
                                           "This can't be undone, but today's backup still has them.",
                                           "Delete") {
                            store.deleteCompleted()
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(Theme.rounded(11, .medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
        }
    }
}
