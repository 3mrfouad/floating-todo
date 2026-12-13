// Reminders.swift — macOS notifications for tasks that have a time.
// Each notification has Complete and Snooze buttons; clicking it opens the task.

import Foundation
import UserNotifications

final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    var onComplete: ((Int64) -> Void)?
    var onSnooze: ((Int64) -> Void)?
    var onOpen: ((Int64) -> Void)?

    /// Notifications only work when running as a proper .app bundle.
    static var available: Bool { Bundle.main.bundleIdentifier != nil }

    private var scheduled = Set<String>()
    private static let category = "todo"

    func setUp() {
        guard Reminders.available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let complete = UNNotificationAction(identifier: "complete", title: "Complete", options: [])
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze 10 Minutes", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Reminders.category, actions: [complete, snooze],
                                   intentIdentifiers: [], options: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // Start clean; sync() schedules everything that is still ahead.
        center.removeAllPendingNotificationRequests()
    }

    /// Makes the pending notifications match the tasks. macOS keeps at most 64, so we keep the next 60.
    func sync(_ todos: [Todo]) {
        guard Reminders.available else { return }
        let center = UNUserNotificationCenter.current()
        if !scheduled.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(scheduled))
            scheduled.removeAll()
        }
        let now = Date()
        let upcoming = todos
            .filter { !$0.done && $0.hasReminder && ($0.dueAt ?? now) > now }
            .sorted { ($0.dueAt ?? now) < ($1.dueAt ?? now) }
            .prefix(60)
        for todo in upcoming {
            guard let due = todo.dueAt else { continue }
            let id = "todo-\(todo.id)"
            schedule(todo, at: due, identifier: id)
            scheduled.insert(id)
        }
    }

    /// Shows the reminder again in 10 minutes.
    func snooze(_ todo: Todo) {
        guard Reminders.available else { return }
        let when = Date().addingTimeInterval(10 * 60)
        schedule(todo, at: when, identifier: "snooze-\(todo.id)-\(Int(when.timeIntervalSince1970))")
    }

    private func schedule(_ todo: Todo, at date: Date, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = todo.displayTitle
        content.body = todo.preview.isEmpty ? "Due at \(Dates.time(todo.dueAt ?? date))" : todo.preview
        content.sound = .default
        content.categoryIdentifier = Reminders.category
        content.userInfo = ["todoID": NSNumber(value: todo.id)]
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("FloatingTodo: couldn't schedule a reminder: %@", error.localizedDescription)
            }
        }
    }

    // Show banners even while the app is running.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let number = response.notification.request.content.userInfo["todoID"] as? NSNumber
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if let id = number?.int64Value {
                switch action {
                case "complete": self.onComplete?(id)
                case "snooze": self.onSnooze?(id)
                default: self.onOpen?(id)
                }
            }
            completionHandler()
        }
    }
}
