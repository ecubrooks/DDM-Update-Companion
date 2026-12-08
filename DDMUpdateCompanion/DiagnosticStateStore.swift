import Foundation
import OSLog

@MainActor
final class DiagnosticStateStore {
    static let shared = DiagnosticStateStore()

    enum Key {
        static let activeIdentifier = "ActiveIdentifier"
        static let updateObserved = "UpdateObserved"
        static let requiredVersion = "RequiredVersion"
        static let firstObservedAt = "FirstObservedAt"
        static let lastObservedAt = "LastObservedAt"
        static let deadline = "Deadline"
        static let lastReminderShown = "LastReminderShown"
        static let reminderStatus = "ReminderStatus"
        static let lastUserAction = "LastUserAction"
    }

    private let fileURL: URL
    private let formatter = ISO8601DateFormatter()

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DDMUpdateCompanion", isDirectory: true)
            .appendingPathComponent("diagnostics.plist")
    }

    func recordActiveUpdate(_ reminder: UpdateReminder, observedAt: Date = .now) {
        update { values in
            if values[Key.activeIdentifier] as? String != reminder.identifier {
                values[Key.activeIdentifier] = reminder.identifier
                values[Key.firstObservedAt] = formatter.string(from: observedAt)
                values.removeValue(forKey: Key.lastReminderShown)
                values.removeValue(forKey: Key.lastUserAction)
            }
            values[Key.updateObserved] = true
            values[Key.requiredVersion] = reminder.requiredVersion
            values[Key.lastObservedAt] = formatter.string(from: observedAt)
            values[Key.deadline] = formatter.string(from: reminder.deadline)
        }
    }

    func recordNoActiveUpdate() {
        update { values in
            values[Key.updateObserved] = false
            values.removeValue(forKey: Key.activeIdentifier)
            values.removeValue(forKey: Key.requiredVersion)
            values.removeValue(forKey: Key.firstObservedAt)
            values.removeValue(forKey: Key.deadline)
            values.removeValue(forKey: Key.lastReminderShown)
            values.removeValue(forKey: Key.reminderStatus)
            values.removeValue(forKey: Key.lastUserAction)
        }
    }

    func recordReminderPresented(at date: Date = .now) {
        set(formatter.string(from: date), forKey: Key.lastReminderShown)
    }

    func recordReminderStatus(_ status: String, deferredUntil: Date? = nil) {
        let description = deferredUntil.map { "Deferred until \(formatter.string(from: $0))" } ?? status
        set(description, forKey: Key.reminderStatus)
    }

    func recordUserAction(_ action: String, at date: Date = .now) {
        set("\(action) at \(formatter.string(from: date))", forKey: Key.lastUserAction)
    }

    private func set(_ value: Any, forKey key: String) {
        update { $0[key] = value }
    }

    private func update(_ mutation: (inout [String: Any]) -> Void) {
        var values = (NSDictionary(contentsOf: fileURL) as? [String: Any]) ?? [:]
        mutation(&values)

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try PropertyListSerialization.data(
                fromPropertyList: values,
                format: .xml,
                options: 0
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.configuration.error(
                "Unable to persist diagnostic state; domain: \((error as NSError).domain, privacy: .public); code: \((error as NSError).code, privacy: .public)"
            )
        }
    }
}
