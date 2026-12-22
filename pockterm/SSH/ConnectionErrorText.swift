import Foundation
import NIOCore
import NIOPosix

/// Readable text for a connection that failed below SSH. SwiftNIO's errors
/// aren't LocalizedErrors, so they came out as "The operation couldn't be
/// completed. (NIOCore.IOError error 1.)". The system has a translated
/// sentence for each of these codes.
enum ConnectionErrorText {
    static func describe(_ error: Error) -> String {
        if let failure = error as? NIOConnectionError, let first = failure.connectionErrors.first {
            return describe(first.error)
        }
        if let io = error as? IOError, let code = POSIXErrorCode(rawValue: io.errnoCode) {
            return POSIXError(code).localizedDescription
        }
        return error.localizedDescription
    }
}
