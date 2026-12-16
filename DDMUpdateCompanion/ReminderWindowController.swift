@preconcurrency import AppKit
import SwiftUI

@MainActor
final class ReminderWindowController {
    private let screenEdgePadding: CGFloat = 20
    private var panel: ReminderPanel?
    private var popupPosition = PopupPosition.upperRight
    private var screenChangeObserver: NotificationObserverToken?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    init() {
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repositionIfVisible()
            }
        }
        screenChangeObserver = NotificationObserverToken(observer)
    }

    func show(
        reminder: UpdateReminder,
        position: PopupPosition = .upperRight,
        updateNow: @escaping () -> Void,
        dismiss: @escaping () -> Void
    ) {
        popupPosition = position
        let reminderView = ReminderView(
            reminder: reminder,
            updateNow: updateNow,
            dismiss: dismiss
        )
        let hostingController = NSHostingController(rootView: reminderView)

        if let panel {
            panel.contentViewController = hostingController
            resize(panel, for: hostingController)
            positionPanel(panel)
            panel.orderFrontRegardless()
            return
        }

        let panel = ReminderPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        panel.contentViewController = hostingController
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .transient]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        resize(panel, for: hostingController)

        self.panel = panel
        positionPanel(panel)
        panel.orderFrontRegardless()
    }

    func dismiss() {
        panel?.orderOut(nil)
    }

    private func resize(
        _ panel: NSPanel,
        for hostingController: NSHostingController<ReminderView>
    ) {
        hostingController.view.layoutSubtreeIfNeeded()
        let fittingHeight = hostingController.view.fittingSize.height
        panel.setContentSize(NSSize(width: 360, height: fittingHeight))
    }

    private func repositionIfVisible() {
        guard let panel, panel.isVisible else {
            return
        }

        positionPanel(panel)
    }

    private func positionPanel(_ panel: NSPanel) {
        guard let screen = activeScreen() else {
            return
        }

        let visibleFrame = screen.visibleFrame
        let origin: NSPoint
        switch popupPosition {
        case .upperRight:
            origin = NSPoint(
                x: visibleFrame.maxX - panel.frame.width - screenEdgePadding,
                y: visibleFrame.maxY - panel.frame.height - screenEdgePadding
            )
        case .upperLeft:
            origin = NSPoint(
                x: visibleFrame.minX + screenEdgePadding,
                y: visibleFrame.maxY - panel.frame.height - screenEdgePadding
            )
        case .center:
            origin = NSPoint(
                x: visibleFrame.midX - panel.frame.width / 2,
                y: visibleFrame.midY - panel.frame.height / 2
            )
        }
        panel.setFrameOrigin(origin)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(
            where: { NSMouseInRect(mouseLocation, $0.frame, false) }
        )
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

/// NotificationCenter's opaque token is safe to remove from any thread during teardown.
private final class NotificationObserverToken: @unchecked Sendable {
    private let observer: NSObjectProtocol

    init(_ observer: NSObjectProtocol) {
        self.observer = observer
    }

    deinit {
        NotificationCenter.default.removeObserver(observer)
    }
}

private final class ReminderPanel: NSPanel {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }
}
