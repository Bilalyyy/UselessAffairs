import Fluent
import FluentSQLiteDriver

// SQLite can reject a concurrent read-to-write upgrade. Retry the whole
// short transaction against a fresh snapshot, never a planner or tool call.
func sqliteTransaction<T: Sendable>(
    on database: any Database,
    _ operation: @escaping @Sendable (any Database) async throws -> T
) async throws -> T {
    var retries = 0
    while true {
        do {
            return try await database.transaction(operation)
        } catch let error as SQLiteError where retries < 5 {
            switch error.reason {
            case .busy, .busyInRecovery, .busyInSnapshot, .busyTimeout, .locked, .lockedBySharedCache:
                try await Task.sleep(for: .milliseconds(10 << retries))
                retries += 1
            default:
                throw error
            }
        }
    }
}
