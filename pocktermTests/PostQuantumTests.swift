import Testing
import SwiftData
import Citadel
import NIOSSH
@testable import pockterm

@Test func mlkemAndSntrupAreClassifiedPostQuantum() {
    #expect(PostQuantum.classify("mlkem768x25519-sha256") == .postQuantum)
    #expect(PostQuantum.classify("sntrup761x25519-sha512@openssh.com") == .postQuantum)
    #expect(PostQuantum.classify("sntrup761x25519-sha512") == .postQuantum)
}

@Test func curveAndGroupExchangesAreClassical() {
    #expect(PostQuantum.classify("curve25519-sha256") == .classical)
    #expect(PostQuantum.classify("ecdh-sha2-nistp256") == .classical)
    #expect(PostQuantum.classify("diffie-hellman-group14-sha256") == .classical)
}

@Test func missingOrEmptyKeyExchangeIsUnknown() {
    #expect(PostQuantum.classify(nil) == .unknown)
    #expect(PostQuantum.classify("") == .unknown)
    #expect(PostQuantum.classify("  ") == .unknown)
}

@Test @MainActor func auditSortsPostQuantumThenClassicalThenNeverConnected() {
    let a = Host(label: "a-never", address: "a")
    let b = Host(label: "b-classical", address: "b"); b.lastKeyExchange = "curve25519-sha256"
    let c = Host(label: "c-pq", address: "c"); c.lastKeyExchange = "mlkem768x25519-sha256"
    let d = Host(label: "d-pq", address: "d"); d.lastKeyExchange = "mlkem768x25519-sha256"
    #expect(PostQuantumAudit.sorted([a, b, d, c]).map(\.label) == ["c-pq", "d-pq", "b-classical", "a-never"])
}

@Test @MainActor func lastKeyExchangeAndRequirementPersist() throws {
    let container = try ModelContainer(
        for: Host.self, Identity.self, SSHKeyRecord.self, KnownHostRecord.self,
        HostGroup.self, Snippet.self,
        configurations: .init(isStoredInMemoryOnly: true))
    let ctx = container.mainContext
    let host = Host(label: "pq", address: "10.0.0.3")
    #expect(host.lastKeyExchange == nil)
    #expect(host.requirePostQuantum == false)
    ctx.insert(host)
    HostConnection.recordKeyExchange("mlkem768x25519-sha256", on: host)
    host.requirePostQuantum = true
    try ctx.save()

    let fetched = try ctx.fetch(FetchDescriptor<Host>())
    #expect(fetched.count == 1)
    #expect(fetched[0].lastKeyExchange == "mlkem768x25519-sha256")
    #expect(fetched[0].requirePostQuantum)

    // A connection that reports nothing must not erase the record.
    HostConnection.recordKeyExchange(nil, on: fetched[0])
    #expect(fetched[0].lastKeyExchange == "mlkem768x25519-sha256")
}

@Test func requirePostQuantumOffersOnlyMlkem() throws {
    guard PostQuantum.osSupportsPostQuantum else { return }
    let all = PostQuantum.defaultKeyExchanges
    #expect(all.count > 1)
    let only = PostQuantum.onlyPostQuantum(from: all)
    #expect(only.count == 1)
    #expect(only.first?.keyExchangeAlgorithmNames == ["mlkem768x25519-sha256"])

    let algorithms = try PostQuantum.algorithms(requirePostQuantum: true)
    guard case .replace(with: let list)? = algorithms.keyExchangeAlgorithms else {
        Issue.record("expected the key exchange list to be replaced"); return
    }
    #expect(list.count == 1)
    #expect(list[0].keyExchangeAlgorithmNames == ["mlkem768x25519-sha256"])
}

@Test func defaultOffersPostQuantumFirstAndKeepsLegacyAppended() throws {
    let algorithms = try PostQuantum.algorithms(requirePostQuantum: false)
    // Not replaced: the legacy exchanges are appended after the defaults.
    guard case .add(let extra)? = algorithms.keyExchangeAlgorithms else {
        Issue.record("expected the legacy exchanges to be appended"); return
    }
    #expect(extra.count == 2)
    if PostQuantum.osSupportsPostQuantum {
        #expect(PostQuantum.defaultKeyExchanges.first?.keyExchangeAlgorithmNames == ["mlkem768x25519-sha256"])
    }
}

@Test func requirePostQuantumFilterIsEmptyWithoutMlkem() {
    // What an OS before 26 sees: no ML-KEM in the defaults.
    let classicalOnly = PostQuantum.defaultKeyExchanges.filter {
        !$0.keyExchangeAlgorithmNames.contains { $0.hasPrefix("mlkem") }
    }
    #expect(PostQuantum.onlyPostQuantum(from: classicalOnly).isEmpty)
    #expect(throws: PostQuantumError.unsupportedByDevice) {
        _ = try PostQuantum.algorithms(requirePostQuantum: true, defaults: classicalOnly)
    }
}

@Test func negotiationFailureReadsAsUnsupportedOnlyWhenRequired() {
    struct Other: Error {}
    #expect(PostQuantum.translate(Other(), requirePostQuantum: true) is Other)
    #expect(PostQuantum.translate(Other(), requirePostQuantum: false) is Other)
    #expect(PostQuantumError.unsupportedByServer.errorDescription?.contains("post-quantum") == true)
}
