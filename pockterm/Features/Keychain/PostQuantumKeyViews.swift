import SwiftUI

/// Why a post-quantum key is not in the Secure Enclave. Shown where the key is
/// made and again on its detail screen, because the next question after "can
/// it go in the Secure Enclave like the other one?" is always "why not?".
struct SecureEnclaveNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Why not the Secure Enclave?")
                    .font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Text("OpenSSH's post-quantum key pairs ML-DSA-44 with Ed25519. Apple does not currently support either one in the Secure Enclave, which offers only the larger ML-DSA-65 and ML-DSA-87 and no Ed25519. So Pockterm keeps this key in your Keychain instead. It stays on this device, is available only while the device is unlocked, and is not synced to iCloud.")
                .font(.subheadline)
            Text("Want it in the Secure Enclave? Tell Apple at [feedbackassistant.apple.com](https://feedbackassistant.apple.com).")
                .font(.subheadline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("secureEnclaveNote")
    }
}

/// Asks for a label, explains the key, and generates it.
struct GeneratePostQuantumKeyView: View {
    @Binding var label: String
    let onGenerate: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Label", text: $label).technicalField()
                } footer: {
                    Text("Creates a post-quantum key pair (ML-DSA-44 + Ed25519) stored in the Keychain. The server needs OpenSSH 10.6 or later.")
                }
                Section {
                    SecureEnclaveNote()
                }
            }
            .navigationTitle("Post-Quantum Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Generate", action: onGenerate)
                        .accessibilityIdentifier("generatePostQuantumKey")
                }
            }
        }
    }
}
