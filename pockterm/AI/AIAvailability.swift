import Foundation
import Observation
import StoreKit

/// Whether the AI assistant exists in this copy of the app.
///
/// China mainland requires a CAC filing for any generative-AI feature, which
/// a bring-your-own-key client for foreign models cannot get. Apple lets an
/// app answer "No" to the China AI declarations when the features are
/// "disabled or geoblocked in China mainland", so the assistant is switched
/// off for the China App Store region (storefront CHN). Hong Kong, Macau and
/// Taiwan are separate storefronts and keep it.
///
/// The App Store region decides, not the device language or location: a
/// traveller with a US account keeps the assistant in Shanghai, and a Chinese
/// account gets no assistant anywhere.
@MainActor @Observable
final class AIAvailability {
    static let shared = AIAvailability()

    nonisolated static let chinaMainland = "CHN"
    /// The last storefront seen, so later launches decide before StoreKit
    /// answers and the assistant never flashes up for a China account.
    static let cacheKey = "aiStorefrontCountry"
    /// Forces a storefront, for tests: `defaults write John-Hancock.pockterm
    /// storefrontOverride CHN` on a simulator, which has no App Store account.
    static let overrideKey = "storefrontOverride"

    enum State: Equatable {
        /// First launch, StoreKit not answered yet: AI stays hidden, so a
        /// fresh China install never draws it even for a moment.
        case unknown
        case resolved(String?)
    }

    private(set) var state: State
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let forced = defaults.string(forKey: Self.overrideKey) {
            state = .resolved(forced)
        } else if let cached = defaults.string(forKey: Self.cacheKey) {
            state = .resolved(cached)
        } else {
            state = .unknown
        }
    }

    var isAvailable: Bool {
        switch state {
        case .unknown: false
        case .resolved(let country): Self.allows(country)
        }
    }

    nonisolated static func allows(_ country: String?) -> Bool {
        country?.uppercased() != chinaMainland
    }

    /// What to decide when StoreKit has no storefront (no App Store account
    /// signed in): the device region, so no install loses the assistant
    /// forever, and a China-region device still doesn't get it.
    nonisolated static func fallback(region: String?) -> String? {
        region?.uppercased() == "CN" ? chinaMainland : nil
    }

    /// Records an answer from StoreKit (nil: it had none).
    func resolve(storefront country: String?, region: String? = Locale.current.region?.identifier) {
        guard defaults.string(forKey: Self.overrideKey) == nil else { return }
        if let country {
            defaults.set(country, forKey: Self.cacheKey)
            state = .resolved(country)
        } else if case .unknown = state {
            state = .resolved(Self.fallback(region: region))
        }
    }

    private var started = false

    /// Reads the storefront, then follows changes (signing into another
    /// country's account) for as long as the app runs.
    func start() {
        guard !started else { return }
        started = true
        guard defaults.string(forKey: Self.overrideKey) == nil else { return }
        // StoreKit can be slow offline; don't leave a first launch without
        // the assistant indefinitely. A later real answer still wins.
        Task {
            try? await Task.sleep(for: .seconds(5))
            resolve(storefront: nil)
        }
        Task {
            resolve(storefront: await Storefront.current?.countryCode)
            for await storefront in Storefront.updates {
                resolve(storefront: storefront.countryCode)
            }
        }
    }
}
