import CryptoKit
import Foundation
import LocalAuthentication

/// The Face ID or Touch ID check in front of a Secure Enclave key.
nonisolated enum Biometry {
    static var isAvailable: Bool {
        #if DEBUG
        if let fake = FakeBiometry.next(consume: false) { return fake != .unavailable }
        #endif
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Whether a new key should demand the sensor for every use. Always, in
    /// the app; a faked check could never satisfy the enclave itself.
    static var guardsNewKeys: Bool {
        #if DEBUG
        return FakeBiometry.next(consume: false) == nil
        #else
        return true
        #endif
    }

    /// Asks for the face or finger, and returns the context that proves it.
    static func check(_ control: SecAccessControl, reason: String) async throws -> LAContext {
        let context = LAContext()
        #if DEBUG
        if let fake = FakeBiometry.next(consume: true) {
            switch fake {
            case .accept: return context
            case .cancel: throw LAError(.userCancel)
            case .unavailable: throw LAError(.biometryNotAvailable)
            case .changed: throw EnclaveKeyError.unusable
            }
        }
        #endif
        _ = try await context.evaluateAccessControl(control, operation: .useKeySign, localizedReason: reason)
        return context
    }
}

#if DEBUG
/// Stands in for the sensor so tests need no one to touch it. Debug builds
/// only: `-fakeBiometry accept,cancel` answers each prompt in turn, and the
/// last answer repeats. The key is still made and used by the real enclave,
/// only without the sensor requirement, so this never opens a key made
/// without it.
nonisolated enum FakeBiometry: String {
    case accept, cancel, unavailable
    /// Another finger or face was enrolled since the key was made.
    case changed

    static let key = "fakeBiometry"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var used = 0

    static func answer(_ script: String?, at index: Int) -> FakeBiometry? {
        let answers = (script ?? "").split(separator: ",").compactMap { FakeBiometry(rawValue: String($0)) }
        guard !answers.isEmpty else { return nil }
        return answers[min(index, answers.count - 1)]
    }

    static func next(consume: Bool) -> FakeBiometry? {
        lock.lock(); defer { lock.unlock() }
        let answer = answer(UserDefaults.standard.string(forKey: key), at: used)
        if consume, answer != nil { used += 1 }
        return answer
    }
}
#endif
