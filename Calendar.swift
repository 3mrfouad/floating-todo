// Calendar.swift — the Calendar tab: a week strip (in the panel header) and the selected day
// as an hour timeline. Click an empty hour to add a task at that time.

import SwiftUI

/// The month title and ‹ Today › buttons. They sit in the panel header on the Calendar tab,
/// with the week strip under them.
enum CalendarNav {
    /// "December 2026", or "Dec – Jan 2027" when the week spans two months.
    static func title(for day: Date) -> String {
        let week = Dates.week(containing: day)
        guard let first = week.first, let last = week.last else { return "" }
        let calendar = Calendar.current
        if calendar.component(.month, from: first) == calendar.component(.month, from: last) {
            return first.formatted(.dateTime.month(.wide).year())
        }
        return first.formatted(.dateTime.month(.abbreviated)) + " – " + last.formatted(.dateTime.month(.abbreviated).year())
    }
}

struct WeekNavButtons: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState

    var body: some View {
        HStack(spacing: 5) {
            CircleIconButton(icon: "chevron.left", size: 22, help: "Previous week") {
                state.showDay(Dates.addDays(-7, to: state.selectedDay))
            }
            PillButton(title: "Today") {
                state.showDay(store.now)
            }
            .help("Go to today")
            CircleIconButton(icon: "chevron.right", size: 22, help: "Next week") {
                state.showDay(Dates.addDays(7, to: state.selectedDay))
            }
        }
    }
}

// MARK: - Week strip

struct WeekStrip: View {
    let days: [Date]
    let selected: Date
    let today: Date
    let counts: [Date: Int]
    let onSelect: (Date) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                DayPill(day: day, isSelected: day == selected, isToday: day == today, count: counts[day] ?? 0) {
                    onSelect(day)
                }
            }
        }
    }
}

struct DayPill: View {
    let day: Date
    let isSelected: Bool
    let isToday: Bool
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(Theme.rounded(15, isSelected || isToday ? Font.Weight.bold : Font.Weight.medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white : (isToday ? Theme.accent : Color.primary))
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in
                        Circle()
                            .fill(isSelected ? Color.white : Theme.accent)
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.clear))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isToday && !isSelected ? Theme.accent.opacity(0.55) : Color.clear, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(day.formatted(date: .complete, time: .omitted))
    }
}

// MARK: - Day timeline

struct DayTimeline: View {
    let day: Date
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState
    @State private var hoveredHour: Int?

    private static let hourHeight: CGFloat = 44

    init(day: Date, store: TodoStore, state: PanelState) {
        self.day = day
        _store = ObservedObject(wrappedValue: store)
        _state = ObservedObject(wrappedValue: state)
    }

    var body: some View {
        let items = store.items(on: day)
        let allDay = items.filter { !$0.dueHasTime }
        let timed = items.filter { $0.dueHasTime }
        let hours = hourRange(timed)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    dayHeader(count: items.count)
                    if !allDay.isEmpty {
                        allDaySection(allDay)
                    }
                    ForEach(hours, id: \.self) { hour in
                        hourRow(hour, tasks: timed.filter { hourOf($0) == hour })
                            .id(hour)
                    }
                }
                .padding(.bottom, 12)
            }
            .onAppear { scrollToStart(proxy, hours: hours, timed: timed) }
            .onChange(of: day) { scrollToStart(proxy, hours: hours, timed: timed) }
        }
    }

    private var isToday: Bool {
        Calendar.current.isDate(day, inSameDayAs: store.now)
    }

    private func hourOf(_ todo: Todo) -> Int {
        Calendar.current.component(.hour, from: todo.dueAt ?? day)
    }

    /// 7 AM to 9 PM, stretched to fit any task (and the current hour) outside that.
    private func hourRange(_ timed: [Todo]) -> [Int] {
        var low = 7
        var high = 21
        for todo in timed {
            low = min(low, hourOf(todo))
            high = max(high, hourOf(todo))
        }
        if isToday {
            let current = Calendar.current.component(.hour, from: store.now)
            low = min(low, current)
            high = max(high, current)
        }
        return Array(low...high)
    }

    /// Shows the current hour on today, else the first task, else 8 AM.
    private func scrollToStart(_ proxy: ScrollViewProxy, hours: [Int], timed: [Todo]) {
        var target = 8
        if isToday {
            target = Calendar.current.component(.hour, from: store.now) - 1
        } else if let first = timed.first {
            target = hourOf(first)
        }
        guard let low = hours.first, let high = hours.last else { return }
        let hour = min(max(target, low), high)
        DispatchQueue.main.async {
            proxy.scrollTo(hour, anchor: .top)
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return date.formatted(.dateTime.hour())
    }

    private func dayHeader(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Dates.dayName(day, now: store.now))
                .font(Theme.rounded(13, .semibold))
            Text(day.formatted(.dateTime.month(.wide).day()))
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer()
            if count > 0 {
                Text("\(count) task\(count == 1 ? "" : "s")")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func allDaySection(_ items: [Todo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "All day", count: items.count)
            ForEach(items) { todo in
                TaskRow(todo: todo, now: store.now, listName: store.list(todo.listID)?.name,
                        store: store, state: state)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
    }

    private func hourRow(_ hour: Int, tasks: [Todo]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(hourLabel(hour))
                .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
                .offset(y: -6)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(tasks) { todo in
                    TimelineItem(todo: todo, now: store.now, store: store, state: state)
                }
                if tasks.isEmpty, hoveredHour == hour {
                    Label("Add at " + hourLabel(hour), systemImage: "plus")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 4)
                        .padding(.top, 4)
                }
            }
            .padding(.top, 5)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, minHeight: DayTimeline.hourHeight, alignment: .topLeading)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
            }
            .overlay(alignment: .topLeading) { nowLine(hour) }
            .contentShape(Rectangle())
            .onTapGesture { addAt(hour) }
            .onHover { inside in
                if inside {
                    hoveredHour = hour
                } else if hoveredHour == hour {
                    hoveredHour = nil
                }
            }
        }
        .padding(.horizontal, 10)
    }

    /// A red line at the current time.
    @ViewBuilder private func nowLine(_ hour: Int) -> some View {
        if isToday, Calendar.current.component(.hour, from: store.now) == hour {
            let minute = CGFloat(Calendar.current.component(.minute, from: store.now))
            HStack(spacing: 0) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                Rectangle()
                    .fill(Color.red)
                    .frame(height: 1.5)
            }
            .offset(x: -3.5, y: DayTimeline.hourHeight * minute / 60 - 3.5)
            .allowsHitTesting(false)
        }
    }

    private func addAt(_ hour: Int) {
        state.draftTime = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)
        state.focusRequest += 1
    }
}

/// A timed task on the timeline: a soft card with the gradient bar on the left.
struct TimelineItem: View {
    let todo: Todo
    let now: Date
    let store: TodoStore
    let state: PanelState
    @State private var hovering = false

    init(todo: Todo, now: Date, store: TodoStore, state: PanelState) {
        self.todo = todo
        self.now = now
        self.store = store
        self.state = state
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { store.toggle(todo.id) }
            } label: {
                Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(todo.done ? Theme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(todo.done ? "Mark as not done" : "Complete")
            VStack(alignment: .leading, spacing: 1) {
                Text(todo.displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .strikethrough(todo.done)
                    .foregroundStyle(todo.done ? Color.secondary : Color.primary)
                    .lineLimit(2)
                    .id(todo.done)   // redraw when done flips (see TaskRow)
                HStack(spacing: 4) {
                    Text(Dates.time(todo.dueAt ?? now))
                        .monospacedDigit()
                    if todo.hasReminder {
                        Image(systemName: "bell.fill")
                    }
                    if todo.focusMinutes > 0 {
                        Image(systemName: "timer")
                        Text(Theme.duration(minutes: todo.focusMinutes))
                    }
                }
                .font(.system(size: 10.5, weight: .regular, design: .rounded))
                .foregroundStyle(todo.isOverdue(at: now) ? Color.red : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Theme.hoverFill : Theme.cardFill)
        )
        .overlay(alignment: .leading) {
            // The colored bar down the left edge.
            RoundedRectangle(cornerRadius: 1.5)
                .fill(todo.done ? AnyShapeStyle(Color.secondary.opacity(0.4)) : AnyShapeStyle(Theme.gradient))
                .frame(width: 3)
                .padding(.vertical, 5)
                .padding(.leading, 4)
        }
        .overlay(alignment: .trailing) {
            if hovering && !todo.done {
                CircleIconButton(icon: "timer", size: 22, filled: true, help: "Focus on this in Floating Timer") {
                    state.startFocus(todo)
                }
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contentShape(Rectangle())
        .onTapGesture { state.openTaskID = todo.id }
        .onHover { hovering = $0 }
        .contextMenu { TaskMenu(todo: todo, store: store, state: state) }
    }
}
