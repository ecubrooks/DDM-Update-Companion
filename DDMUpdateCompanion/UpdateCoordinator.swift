import AppKit
import Foundation
import OSLog

@MainActor
final class UpdateCoordinator {
    private let provider: any UpdateProviding
    private var configuration: ManagedConfiguration
    var configurationLoader: (() -> ManagedConfiguration)?
    var onStatus: ((String, UpdateReminder?) -> Void)?
    var onReminderStatus: ((String, Date?) -> Void)?
    private var isRefreshing = false
    private var refreshRequested = false
    private let reminderWindowController: ReminderWindowController
    private let menuBarController: MenuBarController
    private let deferralStore: ReminderDeferralStore
    private let refreshInterval: Duration

    private var activeReminder: UpdateReminder?
    private var consecutiveMissingReads = 0
    private var lastProviderFailure: String?
    private var lastSuppressionReason: String?
    private(set) var lastSuccessfulRead: Date?

    private var lastReadDescription: String {
        guard let lastSuccessfulRead else { return "No successful DDM read this session." }
        return "Last successful DDM read: \(lastSuccessfulRead.formatted(date: .abbreviated, time: .standard))."
    }
    private var customLogoData: Data?
    private var refreshTask: Task<Void, Never>?
    private var reminderWakeTask: Task<Void, Never>?
    private var reminderWakeDate: Date?

    init(
        provider: any UpdateProviding,
        configuration: ManagedConfiguration,
        reminderWindowController: ReminderWindowController,
        menuBarController: MenuBarController,
        defaults: UserDefaults? = nil,
        refreshInterval: Duration = .seconds(60),
        reminderDelay: TimeInterval = 60 * 60
    ) {
        self.provider = provider
        self.configuration = configuration
        self.reminderWindowController = reminderWindowController
        self.menuBarController = menuBarController
        deferralStore = ReminderDeferralStore(
            defaults: defaults,
            reminderDelay: reminderDelay
        )
        self.refreshInterval = refreshInterval
    }

    func start() {
        guard refreshTask == nil else {
            return
        }

        let configuration = configuration
        refreshTask = Task { [weak self] in
            let logoData = await Task.detached(priority: .utility) {
                configuration.customLogoData()
            }.value

            guard let self else {
                return
            }

            customLogoData = logoData

            while !Task.isCancelled {
                await refresh()

                do {
                    try await Task.sleep(for: refreshInterval)
                } catch {
                    return
                }
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        cancelReminderWake()
        reminderWindowController.dismiss()
        menuBarController.hide()
    }

    func refresh() async {
        guard !isRefreshing else {
            refreshRequested = true
            AppLog.ddm.debug("Overlapping refresh suppressed and coalesced")
            return
        }
        isRefreshing = true
        AppLog.ddm.debug("Refresh started")
        defer {
            isRefreshing = false
            AppLog.ddm.debug("Refresh completed")
        }
        // Coalesce overlapping saves and refresh requests without losing the latest settings.
        repeat {
            refreshRequested = false
            await refreshOnce()
        } while refreshRequested && !Task.isCancelled
    }

    private func refreshOnce() async {
        if let configurationLoader { configuration = configurationLoader() }
        menuBarController.hidePreferences = configuration.hidePreferences
        menuBarController.dotConfiguration = configuration
        let config = configuration
        customLogoData = await Task.detached(priority: .utility) { config.customLogoData() }.value
        guard !Task.isCancelled else { return }
        let result = await provider.fetchUpdate()
        guard !Task.isCancelled else { return }
        let reminder: UpdateReminder
        let status: String
        switch result {
        case .success(let update):
            logProviderRecoveryIfNeeded()
            consecutiveMissingReads = 0
            lastSuccessfulRead = .now
            status = "Managed update detected."
            guard let update, update.isValidForPresentation else {
                onStatus?("No pending managed update was found.", nil)
                clearActiveUpdate()
                return
            }
            reminder = update
            DiagnosticStateStore.shared.recordActiveUpdate(update)
        case .failure(let message):
            consecutiveMissingReads = 0
            logProviderFailureIfNeeded(message)
            status = "Unable to refresh DDM state: " + message + " " + lastReadDescription
            guard let activeReminder else {
                onStatus?(status, nil)
                return
            }
            reminder = activeReminder
        case .missingStateFile:
            logProviderRecoveryIfNeeded()
            consecutiveMissingReads = min(consecutiveMissingReads + 1, 3)
            guard let activeReminder, consecutiveMissingReads < 3 else {
                onStatus?("DDM state file is missing; no cached reminder retained. " + lastReadDescription, nil)
                clearActiveUpdate()
                return
            }
            status = "DDM state file is missing (\(consecutiveMissingReads)/3 checks). Using the last known deadline. " + lastReadDescription
            reminder = activeReminder
        }
        // Reapply current profile settings and time-based presentation on cached targets too.
        // A read error must not freeze the countdown or postpone the MDM deadline.

        let presentedReminder = UpdateReminder(
            identifier: reminder.identifier,
            requiredVersion: reminder.requiredVersion,
            deadline: reminder.deadline,
            title: configuration.popupTitle,
            message: configuration.popupMessage,
            isRequired: reminder.isRequired,
            allowsDeferral: reminder.allowsDeferral,
            deferralCutoff: configuration.deferralCutoff(for: reminder.deadline),
            customLogoData: customLogoData,
            supportURL: configuration.supportURL
        )
        onStatus?(status, presentedReminder)
        let reminderChanged = activeReminder?.identifier != presentedReminder.identifier
            || activeReminder != presentedReminder

        if let previous = activeReminder, previous.identifier != presentedReminder.identifier {
            clearDismissal()
        }

        logEnforcementTransition(from: activeReminder, to: presentedReminder)
        activeReminder = presentedReminder
        menuBarController.show(
            reminder: presentedReminder,
            showReminder: { [weak self] in
                self?.showReminderIgnoringDeferral()
            },
            updateNow: { [weak self] in
                self?.openSoftwareUpdate()
            }
        )

        deferralStore.applySchedule(configuration, to: presentedReminder)
        updateReminderStatus(presentedReminder)
        if !configuration.shouldPresent(presentedReminder) {
            logSuppressionIfChanged("popup disabled or start date not reached")
            reminderWindowController.dismiss()
        } else if configuration.isQuietTime(deadline: presentedReminder.deadline) {
            logSuppressionIfChanged("quiet hours")
            reminderWindowController.dismiss()
        } else if isDeferred(presentedReminder) {
            logSuppressionIfChanged("active deferral")
            reminderWindowController.dismiss()
        } else if deferralStore.isUpdateActionPaused(presentedReminder) {
            logSuppressionIfChanged("Software Update action pause")
            reminderWindowController.dismiss()
        } else if reminderChanged || !reminderWindowController.isVisible {
            lastSuppressionReason = nil
            present(presentedReminder)
        } else {
            lastSuppressionReason = nil
        }
    }

    func resetDeferral() async {
        clearDismissal()
        await refresh()
    }

    private func updateReminderStatus(_ reminder: UpdateReminder) {
        let deferredUntil = deferralStore.deferredUntil(reminder)
        scheduleReminderWake(at: deferredUntil)
        let status: String
        if !configuration.popupEnabled {
            status = "Automatic popups are disabled."
        } else if !configuration.shouldPresent(reminder) {
            status = "Waiting for the configured popup start date."
        } else if configuration.isQuietTime(deadline: reminder.deadline) {
            status = "Automatic popups are paused for quiet hours."
        } else if deferredUntil != nil {
            status = "Reminder deferred."
        } else if deferralStore.isUpdateActionPaused(reminder) {
            status = "Reminders paused for 10 minutes after opening Software Update."
        } else {
            status = "Automatic reminder is active."
        }
        DiagnosticStateStore.shared.recordReminderStatus(status, deferredUntil: deferredUntil)
        onReminderStatus?(status, deferredUntil)
    }

    private func present(_ reminder: UpdateReminder) {
        DiagnosticStateStore.shared.recordReminderPresented()
        AppLog.reminders.notice("Presenting reminder; required version: \(reminder.requiredVersion, privacy: .public); deadline: \(reminder.deadline, privacy: .public)")
        reminderWindowController.show(
            reminder: reminder,
            position: configuration.popupPosition,
            updateNow: { [weak self] in
                self?.openSoftwareUpdate()
            },
            dismiss: { [weak self] in
                self?.remindLater()
            }
        )
    }

    private func showReminderIgnoringDeferral() {
        DiagnosticStateStore.shared.recordUserAction("Show Reminder selected")
        AppLog.userAction.notice("Show Update Reminder selected")
        guard let activeReminder else {
            return
        }

        clearDismissal()
        present(activeReminder)
        updateReminderStatus(activeReminder)
    }

    private func remindLater() {
        guard let activeReminder else {
            return
        }

        let now = Date.now
        DiagnosticStateStore.shared.recordUserAction("Remind Later selected", at: now)
        let nextDate = configuration.nextReminderDate(deadline: activeReminder.deadline, after: now)
        deferralStore.deferReminder(activeReminder, now: now, delay: nextDate.timeIntervalSince(now))
        AppLog.reminders.notice("Reminder deferred until: \(nextDate, privacy: .public)")
        updateReminderStatus(activeReminder)
        reminderWindowController.dismiss()
        AppLog.reminders.debug("Reminder dismissed after deferral")
    }

    private func isDeferred(_ reminder: UpdateReminder) -> Bool {
        deferralStore.isDeferred(reminder)
    }

    private func clearActiveUpdate() {
        if let activeReminder {
            AppLog.ddm.notice("Managed update removed; required version: \(activeReminder.requiredVersion, privacy: .public); deadline: \(activeReminder.deadline, privacy: .public)")
        }
        DiagnosticStateStore.shared.recordNoActiveUpdate()
        activeReminder = nil
        cancelReminderWake()
        lastSuppressionReason = nil
        onReminderStatus?("No pending DDM update.", nil)
        clearDismissal()
        reminderWindowController.dismiss()
        if configuration.hideIconWhenInactive {
            menuBarController.hide()
        } else {
            menuBarController.showInactive()
        }
    }

    private func clearDismissal() {
        deferralStore.clear()
        cancelReminderWake()
    }

    private func scheduleReminderWake(at date: Date?) {
        guard let date else {
            cancelReminderWake()
            return
        }

        guard reminderWakeDate != date else { return }
        reminderWakeTask?.cancel()
        reminderWakeDate = date
        let delay = max(0, date.timeIntervalSinceNow)
        reminderWakeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            reminderWakeTask = nil
            reminderWakeDate = nil
            AppLog.reminders.debug("Reminder deferral wake reached; refreshing presentation state")
            await refresh()
        }
    }

    private func cancelReminderWake() {
        reminderWakeTask?.cancel()
        reminderWakeTask = nil
        reminderWakeDate = nil
    }

    private func logEnforcementTransition(from previous: UpdateReminder?, to current: UpdateReminder) {
        guard previous?.identifier != current.identifier
            || previous?.requiredVersion != current.requiredVersion
            || previous?.deadline != current.deadline
            || previous?.isRequired != current.isRequired else { return }

        if let previous {
            AppLog.ddm.notice("Managed update changed; previous version: \(previous.requiredVersion, privacy: .public); previous deadline: \(previous.deadline, privacy: .public); required version: \(current.requiredVersion, privacy: .public); deadline: \(current.deadline, privacy: .public)")
        } else {
            AppLog.ddm.notice("Managed update detected; required version: \(current.requiredVersion, privacy: .public); deadline: \(current.deadline, privacy: .public)")
        }
    }

    private func logProviderFailureIfNeeded(_ message: String) {
        guard lastProviderFailure != message else {
            AppLog.ddm.debug("DDM refresh failure continues; provider detail: \(message, privacy: .private)")
            return
        }

        lastProviderFailure = message
        AppLog.ddm.error("DDM refresh failed; provider detail: \(message, privacy: .private)")
    }

    private func logProviderRecoveryIfNeeded() {
        guard lastProviderFailure != nil else { return }
        lastProviderFailure = nil
        AppLog.ddm.notice("DDM refresh recovered after a provider failure")
    }

    private func logSuppressionIfChanged(_ reason: String) {
        guard lastSuppressionReason != reason else { return }
        lastSuppressionReason = reason
        AppLog.reminders.debug("Reminder suppressed; reason: \(reason, privacy: .public)")
    }

    private func openSoftwareUpdate() {
        DiagnosticStateStore.shared.recordUserAction("Update Now selected")
        AppLog.userAction.notice("Update Now selected")
        let workspace = NSWorkspace.shared
        let softwareUpdateURL = URL(
            string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        )

        if let softwareUpdateURL, workspace.open(softwareUpdateURL) {
            AppLog.userAction.notice("Software Update settings opened using deep link")
            if let activeReminder { deferralStore.pauseAfterOpeningUpdate(activeReminder) }
            reminderWindowController.dismiss()
            return
        }

        let opened = workspace.open(
            URL(fileURLWithPath: "/System/Applications/System Settings.app")
        )
        if opened {
            AppLog.userAction.notice("System Settings opened using fallback application URL")
            if let activeReminder { deferralStore.pauseAfterOpeningUpdate(activeReminder) }
            reminderWindowController.dismiss()
        } else {
            AppLog.userAction.error("Unable to open Software Update or System Settings")
            onStatus?("Unable to open System Settings. Open Software Update manually.", activeReminder)
        }
    }
}
