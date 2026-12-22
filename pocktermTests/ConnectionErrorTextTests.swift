import Foundation
import NIOCore
import Testing
@testable import pockterm

@Test @MainActor func aResetConnectionReadsAsOne() {
    let text = ConnectionErrorText.describe(IOError(errnoCode: ECONNRESET, reason: "read"))
    #expect(!text.contains("NIOCore"))
    #expect(text.contains("reset"))
}

@Test @MainActor func otherErrorsKeepTheirOwnText() {
    #expect(ConnectionErrorText.describe(SSHEngineError.notConnected) == SSHEngineError.notConnected.localizedDescription)
}
