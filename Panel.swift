// Panel.swift — the floating panel, the global quick-add shortcut, and small AppKit helpers.

import AppKit
import Carbon
import SwiftUI

// MARK: - Floating panel

/// A panel that floats above other apps and takes keyboard focus only when you click into it,
/// so it never pulls you out of the app you're in. Red and yellow buttons hide it to the menu bar.
final class FloatingPanel: NSPanel {
    weak var panelState: PanelState?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    // Lets the text fields accept typing.
    override var canBecomeKey: Bool { true }

    // Red and yellow buttons hide the panel; the app keeps running in the menu bar.
    override func performClose(_ sender: Any?) { orderOut(nil) }
    override func performMiniaturize(_ sender: Any?) { orderOut(nil) }
    override func miniaturize(_ sender: Any?) { orderOut(nil) }

    // Ignore double-clicks on the top strip (they would zoom the panel).
    override func zoom(_ sender: Any?) {}

    // Menu-bar-only apps have no Edit menu, so the usual shortcuts are wired up here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        var action: Selector?
        if flags == .command {
            switch key {
            case "x": action = #selector(NSText.cut(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "v": action = #selector(NSText.paste(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            case "z": action = Selector(("undo:"))
            case "w":
                orderOut(nil)
                return true
            default: break
            }
            // ⌘F search, ⌘N new task, ⌘1…⌘6 views (not while a note is open: it has its own shortcuts).
            if action == nil, let state = panelState, state.openTaskID == nil {
                if key == "f" {
                    state.searching.toggle()
                    state.focusRequest += 1
                    return true
                }
                if key == "n" {
                    state.searching = false
                    state.focusRequest += 1
                    return true
                }
                if let number = Int(key), number >= 1, number <= Tab.allCases.count {
                    state.select(Tab.allCases[number - 1])
                    return true
                }
            }
        } else if flags == [.command, .shift], key == "z" {
            action = Selector(("redo:"))
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Makes the first click on a task count, even when the panel isn't focused yet.
final class PanelHostingView: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Global shortcut

/// A system-wide keyboard shortcut (no Accessibility permission needed).
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action()
            return OSStatus(noErr)
        }, 1, &eventType, context, &handlerRef)
        let hotKeyID = EventHotKeyID(signature: OSType(0x4654_4F44), id: 1)   // 'FTOD'
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    deinit {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let handler = handlerRef { RemoveEventHandler(handler) }
    }
}

/// The quick-add shortcut, picked in the menu bar menu and remembered between launches.
enum QuickAddShortcut: String, CaseIterable {
    case controlOptionSpace, controlOptionN, controlOptionT, off

    private static let defaultsKey = "quickAddShortcut"

    static var current: QuickAddShortcut {
        get {
            let saved = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
            return QuickAddShortcut(rawValue: saved) ?? .controlOptionSpace
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    var title: String {
        switch self {
        case .controlOptionSpace: return "⌃⌥Space"
        case .controlOptionN: return "⌃⌥N"
        case .controlOptionT: return "⌃⌥T"
        case .off: return "Off"
        }
    }

    /// Starts listening for the shortcut. Keep the returned object; releasing it stops the shortcut.
    func register(_ action: @escaping () -> Void) -> HotKey? {
        let modifiers = UInt32(controlKey | optionKey)
        switch self {
        case .controlOptionSpace: return HotKey(keyCode: UInt32(kVK_Space), modifiers: modifiers, action: action)
        case .controlOptionN: return HotKey(keyCode: UInt32(kVK_ANSI_N), modifiers: modifiers, action: action)
        case .controlOptionT: return HotKey(keyCode: UInt32(kVK_ANSI_T), modifiers: modifiers, action: action)
        case .off: return nil
        }
    }
}

// MARK: - Menu helpers

func submenuItem(_ title: String, _ build: (NSMenu) -> Void) -> NSMenuItem {
    let submenu = NSMenu()
    submenu.autoenablesItems = false
    build(submenu)
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = submenu
    return item
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, on: Bool = false, enabled: Bool = true, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

func infoItem(_ title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
}

// MARK: - Dialogs

@MainActor
enum Dialogs {
    /// Asks for a line of text. Returns nil if cancelled.
    static func prompt(_ title: String, _ message: String, _ value: String, _ button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Asks before doing something destructive.
    static func confirm(_ title: String, _ message: String, _ button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func inform(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}
