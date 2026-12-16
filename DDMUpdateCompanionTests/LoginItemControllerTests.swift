import Foundation
import ServiceManagement
import Testing
@testable import DDMUpdateCompanion

@MainActor
struct LoginItemControllerTests {
    @Test func registersAndReconcilesEveryRequest() async {
        let service = FakeLoginItemService(status: .notRegistered)
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let first = await controller.reconcile(requested: true, isManaged: false)
        #expect(first.state == .enabledViaServiceManagement)
        #expect(service.registerCount == 1)

        service.status = .notRegistered
        let second = await controller.reconcile(requested: true, isManaged: false)
        #expect(second.state == .enabledViaServiceManagement)
        #expect(service.registerCount == 2)
    }

    @Test func missingPreferenceOnlyObservesExistingRegistration() async {
        let service = FakeLoginItemService(status: .enabled)
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: nil, isManaged: false)

        #expect(snapshot.state == .enabledViaServiceManagement)
        #expect(service.registerCount == 0)
        #expect(service.unregisterCount == 0)
    }

    @Test func notFoundStatusAttemptsRegistration() async {
        let service = FakeLoginItemService(status: .notFound)
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: true, isManaged: false)

        #expect(snapshot.state == .enabledViaServiceManagement)
        #expect(snapshot.serviceStatus == .enabled)
        #expect(service.registerCount == 1)
        #expect(snapshot.errorDomain == nil)
        #expect(snapshot.errorCode == nil)
    }

    @Test func notFoundRegistrationErrorPreservesErrorIdentity() async {
        let service = FakeLoginItemService(status: .notFound)
        service.registerError = NSError(
            domain: NSOSStatusErrorDomain,
            code: Int(kSMErrorJobNotFound)
        )
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: true, isManaged: false)

        #expect(service.registerCount == 1)
        #expect(snapshot.state == .installationOrSignatureProblem)
        #expect(snapshot.errorDomain == NSOSStatusErrorDomain)
        #expect(snapshot.errorCode == Int(kSMErrorJobNotFound))
    }

    @Test func approvalIsDistinctFromFailure() async {
        let service = FakeLoginItemService(status: .notRegistered)
        service.statusAfterRegister = .requiresApproval
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: true, isManaged: false)

        #expect(snapshot.state == .waitingForUserApproval)
        #expect(snapshot.serviceStatus == .requiresApproval)
    }

    @Test func managedConfigurationHasDistinctState() async {
        let service = FakeLoginItemService(status: .enabled)
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: true, isManaged: true)

        #expect(snapshot.state == .enabledViaServiceManagement)
    }

    @Test func invalidSignatureReportsInstallationProblemAndErrorIdentity() async {
        let service = FakeLoginItemService(status: .notRegistered)
        service.registerError = NSError(
            domain: NSOSStatusErrorDomain,
            code: Int(kSMErrorInvalidSignature)
        )
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: true, isManaged: false)

        #expect(snapshot.state == .installationOrSignatureProblem)
        #expect(snapshot.errorDomain == NSOSStatusErrorDomain)
        #expect(snapshot.errorCode == Int(kSMErrorInvalidSignature))
    }

    @Test func loadedLaunchAgentSuppressesServiceManagementRegistration() async {
        let service = FakeLoginItemService(status: .notRegistered)
        let controller = LoginItemController(
            service: service,
            launchAgentIsLoaded: { true }
        )

        let snapshot = await controller.reconcile(
            requested: true,
            isManaged: true,
            mode: .serviceManagement
        )

        #expect(snapshot.state == .managedByOrganization)
        #expect(service.registerCount == 0)
    }

    @Test func reportsConflictWhenBothMechanismsAreEnabled() async {
        let service = FakeLoginItemService(status: .enabled)
        let controller = LoginItemController(
            service: service,
            launchAgentIsLoaded: { true }
        )

        let snapshot = await controller.reconcile(
            requested: true,
            isManaged: true,
            mode: .serviceManagement
        )

        #expect(snapshot.state == .configurationConflict)
    }

    @Test func externalModeRemovesServiceManagementRegistration() async {
        let service = FakeLoginItemService(status: .enabled)
        let controller = LoginItemController(
            service: service,
            launchAgentIsLoaded: { true }
        )

        let snapshot = await controller.reconcile(
            requested: true,
            isManaged: true,
            mode: .externalLaunchAgent
        )

        #expect(snapshot.state == .managedByOrganization)
        #expect(service.unregisterCount == 1)
    }

    @Test func unregistersWhenExplicitlyDisabled() async {
        let service = FakeLoginItemService(status: .enabled)
        let controller = LoginItemController(service: service, launchAgentIsLoaded: { false })

        let snapshot = await controller.reconcile(requested: false, isManaged: false)

        #expect(snapshot.state == .disabled)
        #expect(service.unregisterCount == 1)
    }
}

private final class FakeLoginItemService: LoginItemServicing {
    var status: LoginItemServiceStatus
    var statusAfterRegister: LoginItemServiceStatus = .enabled
    var registerError: Error?
    var unregisterError: Error?
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0

    init(status: LoginItemServiceStatus) {
        self.status = status
    }

    func register() throws {
        registerCount += 1
        if let registerError {
            throw registerError
        }
        status = statusAfterRegister
    }

    func unregister() async throws {
        unregisterCount += 1
        if let unregisterError {
            throw unregisterError
        }
        status = .notRegistered
    }
}
