import AppKit
import SwiftUI

@MainActor
final class AccountWindowCoordinator: NSObject, NSWindowDelegate, ObservableObject {
    private struct Entry {
        weak var window: NSWindow?
        let accountID: String
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var additionalWindows: [ObjectIdentifier: NSWindowController] = [:]

    func register(_ window: NSWindow, accountID: String?) {
        entries = entries.filter { $0.value.window != nil }
        let id = ObjectIdentifier(window)
        entries[id] = accountID.map { Entry(window: window, accountID: $0) }
    }

    func existingWindow(for accountID: String, excluding source: NSWindow? = nil) -> NSWindow? {
        entries.values.first { entry in
            entry.accountID == accountID && entry.window != nil && entry.window !== source
        }?.window
    }

    func selectAccount(
        _ accountID: String, currentID: String?, inNewWindow: Bool, from source: NSWindow?,
        switchInPlace: (String) -> Void, content: () -> NSView
    ) {
        guard accountID != currentID else { return }
        if inNewWindow {
            openAccount(accountID, from: source, content: content)
        } else {
            switchInPlace(accountID)
            if let source { register(source, accountID: accountID) }
        }
    }

    @discardableResult
    func openAccount(
        _ accountID: String, from source: NSWindow?, content: () -> NSView
    ) -> NSWindow {
        if let source, entries[ObjectIdentifier(source)]?.accountID == accountID {
            return source
        }
        if let window = existingWindow(for: accountID, excluding: source) {
            focus(window)
            return window
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "微信助手"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 950, height: 620)
        window.contentView = content()
        window.delegate = self
        let controller = NSWindowController(window: window)
        additionalWindows[ObjectIdentifier(window)] = controller
        register(window, accountID: accountID)
        if let source {
            let newTopLeft = NSPoint(x: source.frame.minX + 24, y: source.frame.maxY - 24)
            window.setFrameTopLeftPoint(newTopLeft)
            if let screen = source.screen {
                window.setFrame(window.constrainFrameRect(window.frame, to: screen), display: false)
            }
        } else {
            window.center()
        }
        focus(window)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let id = ObjectIdentifier(window)
        entries.removeValue(forKey: id)
        additionalWindows.removeValue(forKey: id)
    }

    private func focus(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
final class AccountWindowAnchor {
    weak var window: NSWindow?
}

struct AccountWindowRegistration: NSViewRepresentable {
    let coordinator: AccountWindowCoordinator
    let anchor: AccountWindowAnchor
    let accountID: String?
    let title: String

    func makeNSView(context: Context) -> RegistrationView {
        RegistrationView()
    }

    func updateNSView(_ view: RegistrationView, context: Context) {
        view.onWindow = { window in
            anchor.window = window
            coordinator.register(window, accountID: accountID)
            window.tabbingMode = .disallowed
            window.title = title
        }
        view.register()
    }

    final class RegistrationView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            register()
        }

        func register() {
            if let window { onWindow?(window) }
        }
    }
}
