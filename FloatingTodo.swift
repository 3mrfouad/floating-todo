// FloatingTodo — a floating todo app for the macOS menu bar.
//
// • Today (with overdue), Upcoming, a Calendar (week strip + day timeline), Inbox, Lists and #tags, and a Done log.
// • Every task is a markdown note (Raycast-style editor). Type dates when adding: "Call Sam fri 3pm".
// • Timed tasks get a notification with Complete and Snooze buttons.
// • Focus on a task: starts a session in the Floating Timer app; finished sessions are logged on the task.
// • ⌃⌥Space (changeable in the menu) opens quick add from any app. The panel floats above other windows on every Space.
// • Data: ~/Library/Application Support/FloatingTodo/todos.sqlite, backed up daily to Backups/.
//
// Build with build.sh (needs Xcode or the Command Line Tools). Runs on macOS 14+.

import AppKit
import Combine
import ServiceManagement
import SwiftUI

let titlebarHeight: CGFloat = 28
let showPanelNote = Notification.Name((Bundle.main.bundleIdentifier ?? "FloatingTodo") + ".showPanel")

// MARK: - Entry point

@main
enum FloatingTodoMain {
    @MainActor static func main() {
        // One copy at a time (two copies would both write the database). Opening it again
        // asks the running copy to show its panel, then quits.
        if let bundleID = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != me }
            if !others.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    showPanelNote, object: nil, userInfo: nil, deliverImmediately: true)
                exit(0)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        withExtendedLifetime(delegate) { app.run() }
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let frameName = "FloatingTodoPanel.v2"

    private var store: TodoStore!
    private let state = PanelState()
    private let reminders = Reminders()
    private var timerLink: TimerLink!
    private var panel: FloatingPanel!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var backupTimer: Timer?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            store = try TodoStore(folder: AppDelegate.dataFolder())
        } catch {
            Dialogs.inform("FloatingTodo can't open its database", String(describing: error))
            NSApp.terminate(nil)
            return
        }
        panel = makePanel()
        setUpStatusItem()
        setUpReminders()
        setUpTimerLink()
        applyShortcut()

        store.backupIfNeeded()
        backupTimer = Timer.scheduledTimer(timeInterval: 3600, target: self, selector: #selector(hourly),
                                           userInfo: nil, repeats: true)

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showFromAnotherCopy), name: showPanelNote, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        showPanel(focus: true)
    }

    // Opening the app again (Finder, Spotlight, Launchpad) shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel(focus: true)
        return false
    }

    @objc private func hourly() {
        store.backupIfNeeded()
    }

    @objc private func showFromAnotherCopy() {
        showPanel(focus: true)
    }

    @objc private func didWake() {
        store.tick()
    }

    private static func dataFolder() throws -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("FloatingTodo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Panel

    private func makePanel() -> FloatingPanel {
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 540))
        panel.title = "FloatingTodo"
        panel.panelState = state

        // Same look as Floating Timer: frosted glass with the content below the top strip.
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        panel.contentView = effect

        let hosting = PanelHostingView(rootView: PanelView(store: store, state: state))
        hosting.sizingOptions = [.minSize]
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: effect.topAnchor, constant: titlebarHeight),
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentMinSize = NSSize(width: 300, height: 420)

        // Saved spot, else top right under the menu bar.
        let restored = panel.setFrameUsingName(AppDelegate.frameName)
        let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(panel.frame) }
        if !restored || !onScreen, let visible = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 16,
                                         y: visible.maxY - panel.frame.height - 10))
        }
        panel.setFrameAutosaveName(AppDelegate.frameName)
        return panel
    }

    private func showPanel(focus: Bool) {
        panel.orderFrontRegardless()
        panel.makeKey()
        if focus { state.focusRequest += 1 }
    }

    private func togglePanel() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            showPanel(focus: true)
        }
    }

    /// The quick-add shortcut: open the panel ready to type a new task (or hide it if it's already up).
    private func quickAdd() {
        if panel.isVisible, panel.isKeyWindow, state.openTaskID == nil, !state.searching {
            panel.orderOut(nil)
            return
        }
        state.openTaskID = nil
        state.searching = false
        if state.tab == .done || (state.tab == .lists && state.openListID == nil && state.openTag == nil) {
            state.select(.inbox)
        }
        showPanel(focus: true)
    }

    /// (Re)registers the quick-add shortcut picked in the menu.
    private func applyShortcut() {
        hotKey = nil   // releasing the old one unregisters it
        hotKey = QuickAddShortcut.current.register { [weak self] in self?.quickAdd() }
    }

    private func open(taskID: Int64) {
        guard store.todo(taskID) != nil else { return }
        state.searching = false
        state.openTaskID = taskID
        showPanel(focus: false)
    }

    // MARK: Reminders

    private func setUpReminders() {
        reminders.onComplete = { [weak self] id in self?.store.setDone(id, true) }
        reminders.onSnooze = { [weak self] id in
            guard let self, let todo = self.store.todo(id) else { return }
            self.reminders.snooze(todo)
        }
        reminders.onOpen = { [weak self] id in self?.open(taskID: id) }
        reminders.setUp()

        // Keep pending notifications in step with the tasks.
        store.$todos
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] todos in self?.reminders.sync(todos) }
            .store(in: &subscriptions)
    }

    // MARK: Floating Timer

    private func setUpTimerLink() {
        timerLink = TimerLink()
        timerLink.onFocusFinished = { [weak self] id, minutes in
            self?.store.recordFocus(id, minutes: minutes)
        }
        timerLink.onNoAnswer = {
            Dialogs.inform("Floating Timer didn't answer",
                           "It needs the latest version to focus on tasks. In the FloatingTimer folder run “bash build.sh install”, then try again.")
        }
        timerLink.start()
        state.focusHandler = { [weak self] todo in self?.startFocus(on: todo) }
    }

    private func startFocus(on todo: Todo) {
        if !timerLink.startFocus(on: todo) {
            Dialogs.inform("Floating Timer isn't installed",
                           "Focus sessions run in the Floating Timer app. In its folder run “bash build.sh install”, then try again.")
        }
    }

    // MARK: Menu bar item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "FloatingTodo")
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        // The number next to the icon: tasks due today, overdue ones included.
        store.$todos.combineLatest(store.$now)
            .map { todos, now in
                todos.filter { !$0.done && ($0.isOverdue(at: now) || $0.dueDay == Dates.startOfDay(now)) }.count
            }
            .removeDuplicates()
            .sink { [weak self] count in
                self?.statusItem.button?.title = count > 0 ? " \(count)" : ""
            }
            .store(in: &subscriptions)
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu(for: event)
        } else {
            togglePanel()
        }
    }

    /// Opens the menu right under the menu bar item that was clicked.
    private func showMenu(for event: NSEvent) {
        let menu = makeMenu()
        if let view = event.window?.contentView {
            let y = view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: y), in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem(panel.isVisible ? "Hide Todos" : "Show Todos") { [weak self] in self?.togglePanel() })
        let shortcut = QuickAddShortcut.current
        menu.addItem(ActionItem(shortcut == .off ? "Quick Add" : "Quick Add  (\(shortcut.title))") { [weak self] in
            self?.quickAdd()
        })
        menu.addItem(submenuItem("Quick Add Shortcut") { submenu in
            for option in QuickAddShortcut.allCases {
                submenu.addItem(ActionItem(option.title, on: option == shortcut) { [weak self] in
                    QuickAddShortcut.current = option
                    self?.applyShortcut()
                })
            }
        })
        menu.addItem(.separator())

        let due = store.todayCount
        menu.addItem(infoItem(due == 0 ? "Nothing due today" : "\(due) due today"))
        menu.addItem(.separator())

        menu.addItem(ActionItem("Export to Markdown…") { [weak self] in self?.exportMarkdown() })
        menu.addItem(ActionItem("Back Up Now") { [weak self] in self?.backUpNow() })
        menu.addItem(ActionItem("Show Backups in Finder") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.store.backupsURL)
        })
        menu.addItem(ActionItem("Show Database in Finder") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.activateFileViewerSelecting([self.store.databaseURL])
        })
        menu.addItem(.separator())

        menu.addItem(ActionItem("Delete Completed…", enabled: store.hasCompleted) { [weak self] in
            self?.deleteCompleted()
        })
        menu.addItem(ActionItem("Launch at Login", on: SMAppService.mainApp.status == .enabled) { [weak self] in
            self?.toggleLaunchAtLogin()
        })
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit FloatingTodo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    // MARK: Menu actions

    private func exportMarkdown() {
        let save = NSSavePanel()
        save.title = "Export Tasks"
        save.nameFieldStringValue = "FloatingTodo.md"
        save.canCreateDirectories = true
        NSApp.activate()
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try store.exportMarkdown().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            Dialogs.inform("Export failed", error.localizedDescription)
        }
    }

    private func backUpNow() {
        if store.backupNow() {
            NSWorkspace.shared.open(store.backupsURL)
        } else {
            Dialogs.inform("Backup failed", "Open Console.app and search for FloatingTodo to see why.")
        }
    }

    private func deleteCompleted() {
        let count = store.todos.filter { $0.done }.count
        let title = "Delete \(count) completed task\(count == 1 ? "" : "s")?"
        guard Dialogs.confirm(title, "This can't be undone, but today's backup still has them.", "Delete") else { return }
        store.deleteCompleted()
    }

    private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            Dialogs.inform("Couldn't change Launch at Login",
                           error.localizedDescription + "\n\nTip: install the app first with “bash build.sh install”.")
        }
    }
}
