# Dependency policy

Pockterm is an SSH client. It holds users' server credentials and private keys,
so a hostile dependency would be about as bad as it gets. The npm failure mode —
`event-stream`, `colors`, `node-ipc` — is a package that was fine when adopted
and later changed hands, or quietly grew an obscure transitive dependency.

**Rule: every resolved package must come from a source a human has vetted.**

Enforced by `scripts/routine-update`, section 2. It is allowlist-based on
purpose. Heuristics like "lots of stars, recently updated" describe a hijacked
package just as well as a healthy one; the only durable question is whether
someone looked.

## Adding a dependency

Before adding to `TRUSTED_OWNERS` / `TRUSTED_REPOS` in
`scripts/routine_update.py`, answer all of these in the entry's comment:

1. **Who owns it?** A person or org with a reputation to lose, ideally reachable.
2. **How long has it existed, and is it still maintained?** Creation date and
   last push.
3. **Who actually commits?** One anonymous account is a different risk from a
   contributor base.
4. **If it is a fork — what does it change versus the parent?** Read the diff.
   Not the description, the diff.
5. **Does it need to exist at all?** The cheapest supply-chain fix is one fewer
   dependency.

Anything not on the list is reported and exits non-zero, even if it builds.

## Currently trusted

| Source | Why |
|---|---|
| `apple/*` | Apple official. 8 of our 12 packages. |
| `migueldeicaza/SwiftTerm` | Miguel de Icaza; 1.6k stars, active since 2019. The terminal emulator. |
| `attaswift/BigInt` | Károly Lőrentey; 815 stars, active since 2015. Pulled in by Citadel. |
| `jhancock1975/Citadel` | Our own fork of `orlandos-nl/Citadel` 0.12.0. The SSH layer. See below. |
| `jhancock1975/swift-nio-ssh` | Our own fork of `apple/swift-nio-ssh` 0.15.5. See below. |

## Our two forks: Citadel and swift-nio-ssh

Citadel needs a pluggable-algorithm API (`NIOSSHAlgorithms` and friends) that
Apple's `swift-nio-ssh` does not have. Rather than depend on someone else's
fork of it, we keep two forks under our own account:

- **`jhancock1975/swift-nio-ssh`** — Apple's 0.15.5 plus that API. Tag
  `0.15.5-pockterm.2`.
- **`jhancock1975/Citadel`** — Citadel 0.12.0 on that fork, with swift-crypto 5
  and BigInt 6. Tag `0.12.0-pockterm.2`.

Both are pinned exactly in the project. bigint, swift-crypto and swift-nio-ssh
are no longer held back by Citadel.

**Upstream is merged by hand.** `scripts/routine-update` reports when
`apple/swift-nio-ssh` has a release newer than 0.15.5 or `orlandos-nl/Citadel` a
release newer than 0.12.1 (`FORK_UPSTREAM` in `scripts/routine_update.py`). When
it does, merge it into the fork, tag a new `-pockterm.N`, bump the pins, and
raise the merged version in `FORK_UPSTREAM`. To retire a fork, get the API
accepted upstream and point back at the original.

## ML-DSA-44 comes from swift-crypto's BoringSSL

`ssh-mldsa44-ed25519` user keys need ML-DSA-44, which CryptoKit does not have
(it ships only 65 and 87). swift-crypto, which Citadel already pulls in, carries
BoringSSL's ML-DSA-44, so `pockterm/SSH/MLDSA44Ed25519.swift` does
`import CCryptoBoringSSL` and calls the `MLDSA44_*` functions directly. No new
package, no vendored code, no pin changed.

That module is swift-crypto's internal C target, not public API. **A swift-crypto
bump must re-run the unit tests** (`scripts/test.sh --build`), in particular
`signatureMadeByOpenSSHVerifies`, which checks a signature OpenSSH itself made,
and the live-sshd tests in `PostQuantumKeyTests` when an OpenSSH 10.6+ sshd is
available. If swift-crypto renames or drops the symbols, the build breaks
loudly; if it changes behaviour, the known-answer test fails.

## Removed

`Wellz26/swift-nio-ssh` — a zero-star fork created and last pushed within the
same 82 seconds, declared by Citadel 0.12.1 (0.10.0–0.12.0 used the author's own
fork; only 0.12.1 switched). Its single commit was benign — one `Package.swift`
line for Mac Catalyst — but an anonymous account supplying an SSH client's
transport is not a dependency to accept by default. Overridden at the project
root; see `docs/backlog.md` for the SwiftPM caveat.
