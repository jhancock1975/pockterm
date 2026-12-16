import Foundation
import Testing
@testable import pockterm

@MainActor struct AIAvailabilityTests {
    private func freshDefaults() -> UserDefaults {
        let name = "AIAvailabilityTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func onlyChinaMainlandLosesTheAssistant() {
        #expect(!AIAvailability.allows("CHN"))
        #expect(!AIAvailability.allows("chn"))
        for other in ["USA", "MEX", "HKG", "MAC", "TWN", "SGP", nil] {
            #expect(AIAvailability.allows(other))
        }
    }

    @Test func hiddenUntilTheFirstAnswerThenCached() {
        let d = freshDefaults()
        let a = AIAvailability(defaults: d)
        #expect(a.state == .unknown)
        #expect(!a.isAvailable)
        a.resolve(storefront: "USA", region: "US")
        #expect(a.isAvailable)
        // The next launch decides before StoreKit answers.
        #expect(AIAvailability(defaults: d).isAvailable)
    }

    @Test func aChinaStorefrontIsRememberedAcrossLaunches() {
        let d = freshDefaults()
        AIAvailability(defaults: d).resolve(storefront: "CHN", region: "US")
        let next = AIAvailability(defaults: d)
        #expect(next.state == .resolved("CHN"))
        #expect(!next.isAvailable)
    }

    @Test func noStorefrontFallsBackToTheDeviceRegion() {
        let us = AIAvailability(defaults: freshDefaults())
        us.resolve(storefront: nil, region: "US")
        #expect(us.isAvailable)
        let cn = AIAvailability(defaults: freshDefaults())
        cn.resolve(storefront: nil, region: "CN")
        #expect(!cn.isAvailable)
    }

    @Test func aLateNilDoesNotUndoARealAnswer() {
        let a = AIAvailability(defaults: freshDefaults())
        a.resolve(storefront: "CHN", region: "US")
        a.resolve(storefront: nil, region: "US")  // the 5 s timeout firing late
        #expect(!a.isAvailable)
    }

    @Test func switchingAccountsFollowsTheNewStorefront() {
        let a = AIAvailability(defaults: freshDefaults())
        a.resolve(storefront: "USA", region: "US")
        a.resolve(storefront: "CHN", region: "US")
        #expect(!a.isAvailable)
        a.resolve(storefront: "HKG", region: "US")
        #expect(a.isAvailable)
    }

    @Test func theTestOverrideWinsOverStoreKit() {
        let d = freshDefaults()
        d.set("CHN", forKey: AIAvailability.overrideKey)
        let a = AIAvailability(defaults: d)
        #expect(!a.isAvailable)
        a.resolve(storefront: "USA", region: "US")
        #expect(!a.isAvailable)
    }

    @Test func theChinaGuideDescribesNoAssistant() {
        let full = HelpContent.privacy
        let china = full.withoutAI()
        func texts(_ t: HelpTopic) -> [String] {
            t.blocks.flatMap { block -> [String] in
                switch block {
                case .paragraph(let r), .heading(let r): [r.key]
                case .bullets(let items): items.map(\.key)
                }
            }
        }
        #expect(texts(full).count - texts(china).count == 2)
        for text in texts(china) {
            for word in ["Assistant", "AI ", "Anthropic", "OpenAI", "Gemini", "model provider"] {
                #expect(!text.contains(word), "\(word) in: \(text)")
            }
        }
        // No other topic talks about the assistant, so dropping these two
        // blocks is the whole job. If a topic gains AI text, extend this.
        for section in HelpContent.sections {
            for topic in section.topics where topic.title.key != full.title.key {
                #expect(texts(topic) == texts(topic.withoutAI()), "\(topic.title.key)")
            }
        }
    }
}
