// TimerLink.swift — starts focus sessions in the Floating Timer app (a separate app) and hears
// back when one finishes. The two apps talk through macOS distributed notifications:
//
//   FloatingTodo  → "app.floatingtimer.startFocus"     userInfo: taskID, title
//   FloatingTimer → "app.floatingtimer.ready"          when it has launched
//   FloatingTimer → "app.floatingtimer.focusStarted"   userInfo: taskID (the answer to startFocus)
//   FloatingTimer → "app.floatingtodo.focusFinished"   userInfo: taskID, minutes

import AppKit

@MainActor
final class TimerLink: NSObject {
    /// BUNDLE_ID in FloatingTimer's build.sh. If you change it there, Floating Timer is still found
    /// by its app name, in /Applications or ~/Applications.
    static let timerBundleID = "com.example.floatingtimer"
    static let timerAppName = "FloatingTimer"

    static let startFocusNote = Notification.Name("app.floatingtimer.startFocus")
    static let timerReadyNote = Notification.Name("app.floatingtimer.ready")
    static let focusStartedNote = Notification.Name("app.floatingtimer.focusStarted")
    static let focusFinishedNote = Notification.Name("app.floatingtodo.focusFinished")

    /// Called with (task id, minutes) when Floating Timer finishes a focus session on a task.
    var onFocusFinished: ((Int64, Int) -> Void)?
    /// Called when Floating Timer is running but doesn't answer (an older build without the link).
    var onNoAnswer: (() -> Void)?

    /// A request waiting for Floating Timer to finish launching.
    private var pending: [AnyHashable: Any]?
    private var launchFallback: Timer?
    private var answerTimeout: Timer?

    /// Starts listening to Floating Timer. Call once at launch.
    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(timerReady), name: TimerLink.timerReadyNote,
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(focusStarted), name: TimerLink.focusStartedNote,
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(focusFinished(_:)), name: TimerLink.focusFinishedNote,
                           object: nil, suspensionBehavior: .deliverImmediately)
    }

    /// Starts a focus session on the task, opening Floating Timer first if it isn't running.
    /// Returns false if Floating Timer isn't installed.
    func startFocus(on todo: Todo) -> Bool {
        let info: [AnyHashable: Any] = ["taskID": String(todo.id), "title": todo.displayTitle]
        if pending != nil {
            pending = info   // still launching: send the latest request when it's ready
            return true
        }
        if timerIsRunning {
            post(info)
            return true
        }
        guard let url = timerAppURL() else {
            return false
        }
        pending = info
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
        // The timer says "ready" once it's up; send anyway after a few seconds in case that's missed.
        launchFallback?.invalidate()
        launchFallback = Timer.scheduledTimer(timeInterval: 5, target: self, selector: #selector(sendPending),
                                              userInfo: nil, repeats: false)
        return true
    }

    private var timerIsRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == TimerLink.timerBundleID
                || app.executableURL?.lastPathComponent == TimerLink.timerAppName
        }
    }

    private func timerAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TimerLink.timerBundleID) {
            return url
        }
        let name = TimerLink.timerAppName + ".app"
        let paths = ["/Applications/" + name, NSHomeDirectory() + "/Applications/" + name]
        guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        return URL(fileURLWithPath: path)
    }

    @objc private func timerReady() {
        sendPending()
    }

    @objc private func sendPending() {
        launchFallback?.invalidate()
        launchFallback = nil
        guard let info = pending else { return }
        pending = nil
        post(info)
    }

    private func post(_ info: [AnyHashable: Any]) {
        DistributedNotificationCenter.default().postNotificationName(
            TimerLink.startFocusNote, object: nil, userInfo: info, deliverImmediately: true)
        answerTimeout?.invalidate()
        answerTimeout = Timer.scheduledTimer(timeInterval: 5, target: self, selector: #selector(noAnswer),
                                             userInfo: nil, repeats: false)
    }

    @objc private func focusStarted() {
        answerTimeout?.invalidate()
        answerTimeout = nil
    }

    @objc private func noAnswer() {
        answerTimeout = nil
        onNoAnswer?()
    }

    @objc private func focusFinished(_ note: Notification) {
        guard let info = note.userInfo,
              let idText = info["taskID"] as? String,
              let id = Int64(idText) else { return }
        let minutes = (info["minutes"] as? Int) ?? 0
        onFocusFinished?(id, minutes)
    }
}
