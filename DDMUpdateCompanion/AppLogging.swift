import Foundation
import OSLog
import ServiceManagement

enum AppLog {
    static let subsystem = "com.ecubrooks.DDMUpdateCompanion"

    static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    static let configuration = Logger(subsystem: subsystem, category: "configuration")
    static let ddm = Logger(subsystem: subsystem, category: "ddm")
    static let reminders = Logger(subsystem: subsystem, category: "reminders")
    static let loginItem = Logger(subsystem: subsystem, category: "loginItem")
    static let userAction = Logger(subsystem: subsystem, category: "userAction")
}

enum LoginItemStatusDescription {
    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "notRegistered"
        case .enabled: "enabled"
        case .requiresApproval: "requiresApproval"
        case .notFound: "notFound"
        @unknown default: "unknown(\(status.rawValue))"
        }
    }
}

enum DDMReadDescription: Equatable {
    case missingStateFile
    case noApplicableDeclaration
    case selectedDeclaration
    case failure(domain: String, code: Int)

    var description: String {
        switch self {
        case .missingStateFile: "state file missing (normal when no managed update has been received)"
        case .noApplicableDeclaration: "state file read; no applicable declaration"
        case .selectedDeclaration: "state file read; declaration selected"
        case .failure(let domain, let code): "state file read failed (domain: \(domain), code: \(code))"
        }
    }

    var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }
}
