import Foundation
#if canImport(os)
import os
#endif

/// Audit 6 / 13: one place to log a failure that used to be swallowed by `try?`. Cancelled tasks are not logged.
/// Uses the unified system log (Console.app, subsystem `com.y.qbb2`); messages carry no keys or tokens.
public enum QBLog {
    public static let subsystem = "com.y.qbb2"

    /// Logs `error` (mapped to `AppError`) for `category` with a short context ("meta for tt123").
    public static func failure(_ category: String, _ context: String, _ error: Error) {
        let mapped = AppError(error)
        guard mapped.isReportable else { return }
        write(category, "\(context): \(mapped) (\(String(describing: type(of: error))))")
    }

    /// Logs a plain note for `category`.
    public static func note(_ category: String, _ message: String) {
        write(category, message)
    }

    private static func write(_ category: String, _ message: String) {
        #if canImport(os)
        Logger(subsystem: subsystem, category: category).error("\(message, privacy: .public)")
        #else
        NSLog("[QB %@] %@", category, message)
        #endif
    }
}
