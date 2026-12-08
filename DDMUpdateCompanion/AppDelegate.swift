import AppKit
import SwiftUI
import ServiceManagement
import OSLog
import Darwin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = PreferencesModel()
    private let menuBarController = MenuBarController()
    private var iconAppearanceObservation: NSKeyValueObservation?
    private var preferencesMenuItem: NSMenuItem?
    private var preferencesWindow: NSWindow?
    private var lastLoginAttempt: Bool?
    private var isApplyingLogin = false
    private var lastObservedLoginStatus: String?
    private let reminderWindowController = ReminderWindowController()
    private let previewWindowController = ReminderWindowController()
    private let updateProvider: any UpdateProviding
    private let configuration: ManagedConfiguration
    private let singleInstanceGuard = SingleInstanceGuard()

    private lazy var updateCoordinator = UpdateCoordinator(
        provider: updateProvider,
        configuration: configuration,
        reminderWindowController: reminderWindowController,
        menuBarController: menuBarController
    )

    override init() {
        let configuration = ManagedConfiguration.load()
        self.configuration = configuration

        updateProvider = configuration.displayOnlyModeEnabled
            ? MockUpdateProvider(configuration: configuration)
            : DDMUpdateProvider()

        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard singleInstanceGuard.acquire() else {
            AppLog.lifecycle.notice("Another DDM Update Companion instance is already running; terminating duplicate process")
            NSApplication.shared.terminate(nil)
            return
        }

        NSApplication.shared.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard singleInstanceGuard.isAcquired else { return }

        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        AppLog.lifecycle.notice("Application launched; version: \(version, privacy: .public); build: \(build, privacy: .public); macOS: \(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public)")
        updateApplicationIcon()
        iconAppearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateApplicationIcon()
            }
        }
        installQuitMenu()
        menuBarController.showPreferences = { [weak self] in self?.showPreferences() }
        updateCoordinator.configurationLoader = { [weak self] in
            let configuration = ManagedConfiguration.load()
            self?.preferencesMenuItem?.isHidden = configuration.hidePreferences
            Task { await self?.applyLoginPreference() }
            return configuration
        }
        updateCoordinator.onStatus = { [weak self] status, reminder in
            guard let self else { return }
            preferences.status = configuration.displayOnlyModeEnabled ? "Display only: " + status : status
            preferences.activeVersion = reminder?.requiredVersion
            preferences.activeDeadline = reminder?.deadline
            preferences.lastChecked = .now
            preferences.refreshManagedKeys()
        }
        updateCoordinator.onReminderStatus = { [weak self] status, date in
            self?.preferences.reminderStatus = status
            self?.preferences.deferredUntil = date
        }
        preferences.onResetDeferral = { [weak self] in
            Task { await self?.updateCoordinator.resetDeferral() }
        }
        preferences.onOpenLoginSettings = { SMAppService.openSystemSettingsLoginItems() }
        preferences.onPreview = { [weak self] reminder in
            guard let self else { return }
            previewWindowController.show(
                reminder: reminder,
                position: ManagedConfiguration.load().popupPosition,
                updateNow: { [weak self] in self?.previewWindowController.dismiss() },
                dismiss: { [weak self] in self?.previewWindowController.dismiss() }
            )
        }
        preferences.onApply = { [weak self] in
            self?.lastLoginAttempt = nil
            Task { await self?.updateCoordinator.refresh() }
        }
        preferences.onRefresh = { [weak self] in
            Task { await self?.updateCoordinator.refresh() }
        }
        updateCoordinator.start()
        if ProcessInfo.processInfo.arguments.contains("--preferences") {
            showPreferences()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.lifecycle.notice("Application will terminate")
        updateCoordinator.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPreferences()
        return true
    }

    @objc func showAbout() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.orderFrontStandardAboutPanel()
    }

    @objc func showPreferences() {
        preferences.reload()
        if preferencesWindow == nil {
            let controller = NSHostingController(rootView: PreferencesView(model: preferences))
            let window = NSWindow(contentViewController: controller)
            window.title = "DDM Update Companion Preferences"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 640, height: 740))
            window.isReleasedWhenClosed = false
            window.center()
            preferencesWindow = window
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    private func applyLoginPreference() async {
        guard !isApplyingLogin else { return }
        isApplyingLogin = true
        defer { isApplyingLogin = false }
        let service = SMAppService.mainApp
        recordLoginItemStatus(service.status)
        let requested = ManagedConfiguration.load().launchAtLogin
        // An absent preference must not unregister a login item the user added in macOS.
        if UserDefaults.standard.object(forKey: ManagedConfiguration.Key.launchAtLogin) != nil,
           lastLoginAttempt != requested {
            lastLoginAttempt = requested
            do {
                if requested && service.status == .notRegistered {
                    try service.register()
                } else if !requested && (service.status == .enabled || service.status == .requiresApproval) {
                    try await service.unregister()
                }
            } catch {
                let nsError = error as NSError
                AppLog.loginItem.error("Login item registration change failed; requested enabled: \(requested, privacy: .public); domain: \(nsError.domain, privacy: .public); code: \(nsError.code, privacy: .public); description: \(nsError.localizedDescription, privacy: .private); userInfo: \(String(describing: nsError.userInfo), privacy: .private)")
                recordLoginItemStatus(service.status)
                preferences.loginStatus = "Unable to change launch at login: " + error.localizedDescription
                preferences.loginNeedsApproval = service.status == .requiresApproval
                return
            }
        }
        recordLoginItemStatus(service.status)
        preferences.loginNeedsApproval = service.status == .requiresApproval
        switch service.status {
        case .enabled: preferences.loginStatus = "Launch at login is enabled."
        case .requiresApproval: preferences.loginStatus = "Allow the app in System Settings > General > Login Items."
        case .notRegistered: preferences.loginStatus = "Launch at login is off."
        case .notFound: preferences.loginStatus = "Login item unavailable. Install the signed app in Applications."
        @unknown default: preferences.loginStatus = "Login item status is unavailable."
        }
    }

    private func recordLoginItemStatus(_ status: SMAppService.Status) {
        let description = LoginItemStatusDescription.describe(status)
        guard description != lastObservedLoginStatus else { return }
        AppLog.loginItem.notice("SMAppService status transition: \(self.lastObservedLoginStatus ?? "unobserved", privacy: .public) -> \(description, privacy: .public)")
        lastObservedLoginStatus = description
    }

    private func updateApplicationIcon() {
        // Finder uses the bundled AppIcon; the running app follows the current appearance.
        let isDark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let name = isDark ? "CompanionIconDark" : "CompanionIconLight"
        if let icon = NSImage(named: NSImage.Name(name)) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    private func installQuitMenu() {
        let mainMenu = NSMenu()
        let applicationMenuItem = NSMenuItem()
        let applicationMenu = NSMenu()

        let aboutItem = applicationMenu.addItem(
            withTitle: "About DDM Update Companion", action: #selector(showAbout), keyEquivalent: "a"
        )
        aboutItem.target = self
        aboutItem.keyEquivalentModifierMask = [.command, .option]
        aboutItem.isHidden = true
        aboutItem.allowsKeyEquivalentWhenHidden = true

        let preferencesItem = applicationMenu.addItem(
            withTitle: "Preferences…", action: #selector(showPreferences), keyEquivalent: ","
        )
        preferencesItem.target = self
        preferencesItem.isHidden = configuration.hidePreferences
        preferencesItem.allowsKeyEquivalentWhenHidden = true
        preferencesMenuItem = preferencesItem
        applicationMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit DDM Update Companion",
            action: #selector(MenuBarController.quitSelected),
            keyEquivalent: "q"
        )
        quitItem.target = menuBarController
        applicationMenu.addItem(quitItem)
        applicationMenuItem.submenu = applicationMenu
        mainMenu.addItem(applicationMenuItem)

        NSApplication.shared.mainMenu = mainMenu
    }
}

private final class SingleInstanceGuard {
    private var lockFileDescriptor: Int32 = -1
    private(set) var isAcquired = false

    func acquire() -> Bool {
        guard !isAcquired else { return true }

        do {
            let cacheDirectory = try FileManager.default.url(
                for: .cachesDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let appDirectory = cacheDirectory.appendingPathComponent(
                Bundle.main.bundleIdentifier ?? "com.ecubrooks.DDMUpdateCompanion",
                isDirectory: true
            )
            try FileManager.default.createDirectory(
                at: appDirectory,
                withIntermediateDirectories: true
            )
            let lockURL = appDirectory.appendingPathComponent("instance.lock")
            let descriptor = Darwin.open(lockURL.path, O_CREAT | O_RDWR, mode_t(0o600))
            guard descriptor >= 0 else {
                AppLog.lifecycle.error("Unable to open the single-instance lock file; errno: \(errno, privacy: .public)")
                return false
            }

            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                Darwin.close(descriptor)
                return false
            }

            lockFileDescriptor = descriptor
            isAcquired = true
            return true
        } catch {
            AppLog.lifecycle.error("Unable to prepare the single-instance lock: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    deinit {
        guard lockFileDescriptor >= 0 else { return }
        flock(lockFileDescriptor, LOCK_UN)
        Darwin.close(lockFileDescriptor)
    }
}
