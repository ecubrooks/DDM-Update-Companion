import Darwin
import Foundation
import OSLog
import Security
import ServiceManagement

enum LoginItemServiceStatus: String, Equatable, Sendable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
    case unknown
}

enum LoginItemState: Equatable, Sendable {
    case enabledViaServiceManagement
    case waitingForUserApproval
    case disabled
    case managedByOrganization
    case configurationConflict
    case installationOrSignatureProblem

    var title: LocalizedStringResource {
        switch self {
        case .enabledViaServiceManagement: "Enabled via Service Management"
        case .waitingForUserApproval: "Waiting for user approval"
        case .disabled: "Disabled"
        case .managedByOrganization: "Managed by the organization"
        case .configurationConflict: "Configuration conflict — both Service Management and LaunchAgent are enabled"
        case .installationOrSignatureProblem: "Installation or signature problem"
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .enabledViaServiceManagement:
            "The app will launch when you log in."
        case .waitingForUserApproval:
            "Registration succeeded. Allow the app in System Settings > General > Login Items."
        case .disabled:
            "The app is not registered to launch at login."
        case .managedByOrganization:
            "A managed LaunchAgent controls whether this app launches at login."
        case .configurationConflict:
            "Remove one launch mechanism so the app starts only once."
        case .installationOrSignatureProblem:
            "Install the properly signed app in Applications, then try again."
        }
    }

    var needsSettingsButton: Bool {
        self == .waitingForUserApproval
    }
}

struct LoginItemSnapshot: Equatable, Sendable {
    let state: LoginItemState
    let serviceStatus: LoginItemServiceStatus
    let errorDomain: String?
    let errorCode: Int?
}

protocol LoginItemServicing: AnyObject {
    var status: LoginItemServiceStatus { get }
    func register() throws
    func unregister() async throws
}

@MainActor
final class LoginItemController {
    private let service: any LoginItemServicing
    private let bundle: Bundle
    private let launchAgentIsLoaded: @Sendable () async -> Bool
    private var lastObservedStatus: LoginItemServiceStatus?

    init(
        service: (any LoginItemServicing)? = nil,
        bundle: Bundle = .main,
        launchAgentIsLoaded: @escaping @Sendable () async -> Bool = ManagedLaunchAgentDetector.isLoaded
    ) {
        self.service = service ?? MainAppLoginItemService()
        self.bundle = bundle
        self.launchAgentIsLoaded = launchAgentIsLoaded
    }

    func reconcile(
        requested: Bool?,
        isManaged: Bool,
        mode: LaunchAtLoginMode = .serviceManagement
    ) async -> LoginItemSnapshot {
        let before = service.status
        let externalAgentLoaded = await launchAgentIsLoaded()
        logContext(
            status: before,
            mode: mode,
            isManaged: isManaged,
            externalAgentLoaded: externalAgentLoaded
        )

        var operationError: NSError?
        do {
            if mode == .externalLaunchAgent {
                if before == .enabled || before == .requiresApproval {
                    try await service.unregister()
                }
            } else if !externalAgentLoaded, let requested {
                if requested && (before == .notRegistered || before == .notFound) {
                    try service.register()
                } else if !requested && (before == .enabled || before == .requiresApproval) {
                    try await service.unregister()
                }
            }
        } catch {
            operationError = error as NSError
            log(error: operationError!, requested: requested)
        }

        let after = service.status
        logTransition(from: before, to: after)

        return LoginItemSnapshot(
            state: state(
                for: after,
                error: operationError,
                externalAgentLoaded: externalAgentLoaded
            ),
            serviceStatus: after,
            errorDomain: operationError?.domain,
            errorCode: operationError?.code
        )
    }

    private func state(
        for status: LoginItemServiceStatus,
        error: NSError?,
        externalAgentLoaded: Bool
    ) -> LoginItemState {
        if externalAgentLoaded && (status == .enabled || status == .requiresApproval) {
            return .configurationConflict
        }
        if status == .notFound || error.map(isInstallationOrSignatureError) == true {
            return .installationOrSignatureProblem
        }
        if externalAgentLoaded {
            return .managedByOrganization
        }
        if status == .requiresApproval {
            return .waitingForUserApproval
        }
        switch status {
        case .enabled:
            return .enabledViaServiceManagement
        case .notRegistered:
            return .disabled
        case .requiresApproval:
            return .waitingForUserApproval
        case .notFound, .unknown:
            return .installationOrSignatureProblem
        }
    }

    private func isInstallationOrSignatureError(_ error: NSError) -> Bool {
        let knownCodes = [
            kSMErrorInvalidSignature,
            kSMErrorJobNotFound,
            kSMErrorJobPlistNotFound,
            kSMErrorToolNotValid,
            kSMErrorAuthorizationFailure
        ]
        return knownCodes.contains { Int($0) == error.code }
    }

    private func logContext(
        status: LoginItemServiceStatus,
        mode: LaunchAtLoginMode,
        isManaged: Bool,
        externalAgentLoaded: Bool
    ) {
        let context = CodeSigningContext.current(bundle: bundle)
        AppLog.loginItem.notice(
            "Reconciling login item; bundlePath: \(context.bundlePath, privacy: .public); executablePath: \(context.executablePath, privacy: .public); inApplications: \(context.isInApplications, privacy: .public); build: \(context.buildContext, privacy: .public); bundleID: \(context.bundleIdentifier, privacy: .public); signingID: \(context.signingIdentifier, privacy: .public); teamID: \(context.teamIdentifier, privacy: .public); mode: \(mode.rawValue, privacy: .public); managed: \(isManaged, privacy: .public); launchAgentLoaded: \(externalAgentLoaded, privacy: .public); statusBefore: \(status.rawValue, privacy: .public)"
        )
    }

    private func logTransition(from before: LoginItemServiceStatus, to after: LoginItemServiceStatus) {
        guard lastObservedStatus != after || before != after else { return }
        AppLog.loginItem.notice(
            "Login item status; before: \(before.rawValue, privacy: .public); after: \(after.rawValue, privacy: .public)"
        )
        lastObservedStatus = after
    }

    private func log(error: NSError, requested: Bool?) {
        let category = LoginItemErrorDescription.describe(error)
        AppLog.loginItem.error(
            "Login item change failed; requested: \(String(describing: requested), privacy: .public); category: \(category, privacy: .public); domain: \(error.domain, privacy: .public); code: \(error.code, privacy: .public); description: \(error.localizedDescription, privacy: .private)"
        )
    }
}

private final class MainAppLoginItemService: LoginItemServicing {
    private let service = SMAppService.mainApp

    var status: LoginItemServiceStatus {
        switch service.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }

    func register() throws {
        try service.register()
    }

    func unregister() async throws {
        try await service.unregister()
    }
}

enum ManagedLaunchAgentDetector {
    nonisolated static let label = "com.ecubrooks.DDMUpdateCompanion.launcher"

    static func isLoaded() async -> Bool {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["print", "gui/\(getuid())/\(label)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }
}

private struct CodeSigningContext {
    let bundlePath: String
    let executablePath: String
    let isInApplications: Bool
    let buildContext: String
    let bundleIdentifier: String
    let signingIdentifier: String
    let teamIdentifier: String

    static func current(bundle: Bundle) -> CodeSigningContext {
        var signingIdentifier = "unavailable"
        var teamIdentifier = "unavailable"
        var staticCode: SecStaticCode?
        if SecStaticCodeCreateWithPath(bundle.bundleURL as CFURL, [], &staticCode) == errSecSuccess,
           let staticCode {
            var information: CFDictionary?
            if SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
               let values = information as? [CFString: Any] {
                signingIdentifier = values[kSecCodeInfoIdentifier] as? String ?? signingIdentifier
                teamIdentifier = values[kSecCodeInfoTeamIdentifier] as? String ?? teamIdentifier
            }
        }

        #if DEBUG
        let buildContext = "debug"
        #else
        let buildContext = "release"
        #endif

        let path = bundle.bundleURL.standardizedFileURL.path
        return CodeSigningContext(
            bundlePath: path,
            executablePath: bundle.executableURL?.path ?? "unavailable",
            isInApplications: path == "/Applications/\(bundle.bundleURL.lastPathComponent)",
            buildContext: buildContext,
            bundleIdentifier: bundle.bundleIdentifier ?? "unavailable",
            signingIdentifier: signingIdentifier,
            teamIdentifier: teamIdentifier
        )
    }
}

enum LoginItemErrorDescription {
    static func describe(_ error: NSError) -> String {
        switch error.code {
        case Int(kSMErrorInvalidSignature): "invalid-signature"
        case Int(kSMErrorJobNotFound), Int(kSMErrorJobPlistNotFound), Int(kSMErrorToolNotValid): "not-found"
        case Int(kSMErrorAuthorizationFailure): "authorization"
        case Int(kSMErrorLaunchDeniedByUser): "user-denied"
        case Int(kSMErrorAlreadyRegistered): "already-registered"
        default: "other"
        }
    }
}
