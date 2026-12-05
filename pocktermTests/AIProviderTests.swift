import Testing
import Foundation
@testable import pockterm

@Test @MainActor func everyProviderHasValidMetadata() {
    var keyIDs = Set<String>()
    for provider in AIProvider.allCases {
        #expect(!provider.displayName.isEmpty)
        #expect(keyIDs.insert(provider.keychainKeyID).inserted)   // unique per provider
        // A self-hosted server's address, model and key are the user's own.
        guard provider.requiresAPIKey else { continue }
        #expect(!provider.defaultModel.isEmpty)
        #expect(provider.baseURL?.scheme == "https")
        #expect(provider.apiKeyHelpURL?.scheme == "https")
    }
}

@Test @MainActor func anthropicDefaultsToOpus() {
    #expect(AIProvider.anthropic.defaultModel == "claude-opus-4-8")
}

@Test @MainActor func metaDefaultsToMuseSpark() {
    #expect(AIProvider.meta.defaultModel == "muse-spark-1.3")
    #expect(AIProvider.meta.displayName == "Meta (Muse)")
}

@Test @MainActor func googleUsesGeminisOpenAICompatibleEndpoint() {
    #expect(AIProvider.google.displayName == "Google (Gemini)")
    #expect(AIProvider.google.defaultModel == "gemini-3.8-flash")
    #expect(AIProvider.google.baseURL?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
    #expect(AIProvider.google.modelsURL?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/openai/models")
    #expect(AIProvider.google.apiKeyHelpURL?.absoluteString == "https://aistudio.google.com/apikey")
    #expect(AIProvider.google.requiresAPIKey)
}
