// EditorScreen.swift — one task's note, its schedule, its list and its focus time.

import AppKit
import SwiftUI

struct TaskEditorScreen: View {
    let todo: Todo
    @ObservedObject var store: TodoStore
    @ObservedObject var state: PanelState
    @State private var showingSchedule = false

    init(todo: Todo, store: TodoStore, state: PanelState) {
        self.todo = todo
        _store = ObservedObject(wrappedValue: store)
        _state = ObservedObject(wrappedValue: state)
    }

    var body: some View {
        VStack(spacing: 0) {
            actions
            chips
            Divider()
                .opacity(0.6)
            MarkdownEditor(text: todo.markdown,
                           onChange: { text in store.saveText(id: todo.id, markdown: text) },
                           onEscape: { close() })
        }
    }

    // MARK: Top row: back, focus, complete, delete

    private var actions: some View {
        HStack(spacing: 6) {
            CircleIconButton(icon: "chevron.left", help: "Back (Esc)") { close() }
            Spacer()
            if !todo.done {
                PillButton(title: "Focus", icon: "timer", prominent: true) {
                    state.startFocus(todo)
                }
                .help("Start a focus session on this in Floating Timer")
            }
            CircleIconButton(icon: "checkmark", filled: todo.done,
                             help: todo.done ? "Completed. Click to mark as not done" : "Complete") {
                withAnimation(.easeOut(duration: 0.2)) { store.toggle(todo.id) }
            }
            CircleIconButton(icon: "trash", help: "Delete task") { delete() }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    // MARK: Chips: schedule, list, focus time

    private var chips: some View {
        HStack(spacing: 5) {
            Button { showingSchedule = true } label: {
                Chip(text: scheduleTitle, icon: todo.hasReminder ? "bell.fill" : "calendar",
                     tint: scheduleTint, strong: todo.dueAt != nil)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Date, time and reminder")
            .popover(isPresented: $showingSchedule, arrowEdge: .bottom) {
                SchedulePopover(todo: todo, store: store)
            }

            Button { showListMenu() } label: {
                Chip(text: store.list(todo.listID)?.name ?? "No list", icon: "folder.fill")
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Move to a list")

            if todo.focusMinutes > 0 {
                Chip(text: Theme.duration(minutes: todo.focusMinutes) + " focused", icon: "timer", tint: Theme.focus)
                    .help("\(todo.focusSessions) focus session\(todo.focusSessions == 1 ? "" : "s") in Floating Timer")
            }

            Spacer(minLength: 4)

            Image(systemName: "questionmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .help("⌘B bold · ⌘I italic · ⌘E code · ⌘K link · ⇧⌘X strikethrough · ⇧⌘L checklist · Return continues a list · Tab indents · ⌘-click opens a link · Esc goes back")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var scheduleTitle: String {
        guard let due = todo.dueAt else { return "Schedule" }
        let day = Dates.dayName(due, now: store.now)
        return todo.dueHasTime ? day + ", " + Dates.time(due) : day
    }

    private var scheduleTint: Color {
        if todo.isOverdue(at: store.now) { return .red }
        return todo.dueAt == nil ? .secondary : Theme.accent
    }

    /// The list picker, as a plain menu under the pointer.
    private func showListMenu() {
        let store = self.store
        let id = todo.id
        let current = todo.listID
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem("No List", on: current == nil) { store.setList(id, nil) })
        if !store.lists.isEmpty {
            menu.addItem(.separator())
        }
        for list in store.lists {
            let listID = list.id
            menu.addItem(ActionItem(list.name, on: current == listID) { store.setList(id, listID) })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("New List…") {
            if let name = Dialogs.prompt("New List", "Give the list a name.", "", "Create"),
               let newID = store.createList(name) {
                store.setList(id, newID)
            }
        })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func close() {
        store.deleteIfEmpty(todo.id)
        state.openTaskID = nil
        state.focusRequest += 1
    }

    private func delete() {
        state.openTaskID = nil
        withAnimation(.easeOut(duration: 0.2)) { store.delete(todo.id) }
    }
}

/// Day, optional time, and reminder. Every change is saved straight away.
struct SchedulePopover: View {
    let todo: Todo
    let store: TodoStore
    @State private var day: Date
    @State private var time: Date
    @State private var hasDate: Bool
    @State private var hasTime: Bool
    @State private var remind: Bool

    init(todo: Todo, store: TodoStore) {
        self.todo = todo
        self.store = store
        let nineAM = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        _day = State(initialValue: todo.dueAt ?? Date())
        _time = State(initialValue: todo.dueHasTime ? (todo.dueAt ?? nineAM) : nineAM)
        _hasDate = State(initialValue: todo.dueAt != nil)
        _hasTime = State(initialValue: todo.dueHasTime)
        _remind = State(initialValue: todo.remind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                quickButton("Today", days: 0)
                quickButton("Tomorrow", days: 1)
                quickButton("Next Week", days: 7)
            }
            DatePicker("Day", selection: dayBinding, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            Toggle("At a set time", isOn: timeBinding)
            if hasTime {
                HStack(spacing: 10) {
                    DatePicker("Time", selection: clockBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Toggle("Remind me", isOn: remindBinding)
                }
            }
            if hasDate {
                Button("Remove Date") {
                    hasDate = false
                    hasTime = false
                    store.setDue(todo.id, nil, hasTime: false, remind: remind)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.red)
                .focusable(false)
            } else {
                Text("No date yet. Pick a day to schedule it.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(width: 250)
        .tint(Theme.accent)
    }

    private func quickButton(_ title: String, days: Int) -> some View {
        PillButton(title: title) {
            day = Dates.addDays(days, to: Date())
            save()
        }
    }

    private var dayBinding: Binding<Date> {
        Binding(get: { day }, set: { newValue in
            day = newValue
            save()
        })
    }

    private var clockBinding: Binding<Date> {
        Binding(get: { time }, set: { newValue in
            time = newValue
            save()
        })
    }

    private var timeBinding: Binding<Bool> {
        Binding(get: { hasTime }, set: { newValue in
            hasTime = newValue
            save()
        })
    }

    private var remindBinding: Binding<Bool> {
        Binding(get: { remind }, set: { newValue in
            remind = newValue
            save()
        })
    }

    private func save() {
        hasDate = true
        let due = hasTime ? Dates.combine(day: day, time: time) : Dates.startOfDay(day)
        store.setDue(todo.id, due, hasTime: hasTime, remind: remind)
    }
}
