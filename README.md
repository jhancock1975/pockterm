<div align="center">

<img src="pockterm/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="120" alt="Pockterm icon">

# Pockterm

**Post-quantum SSH and SFTP for iPhone and iPad. Native, free and open source, with no account and no tracking.**

English | [简体中文](README.zh-CN.md)

[![Download on the App Store](https://img.shields.io/badge/Download-App%20Store-0D96F6?logo=apple&logoColor=white)](https://apps.apple.com/app/id6789968094)
[![Post-quantum: ML-KEM + ML-DSA](https://img.shields.io/badge/Post--quantum-ML--KEM%20%2B%20ML--DSA-1DB866)](#your-ssh-ready-for-quantum-computers)
[![Licence: Apache 2.0](https://img.shields.io/badge/Licence-Apache%202.0-blue)](LICENSE)

</div>

---

Pockterm exists because none of the free iPhone terminals did what I wanted.
Full-screen console apps — `vim`, `htop`, `tmux`, anything drawing a TUI —
render properly instead of turning into garbled text.

![Quantum-ready SSH, in your pocket. ML-KEM-768 + X25519 key exchange, ML-DSA-44 + Ed25519 login keys.](docs/images/quantum-ready.png)

## Your SSH, ready for quantum computers

Somebody can record your encrypted traffic today, keep it, and open it once a
big enough quantum computer exists. It's called *harvest now, decrypt later*,
and classical key exchange has no answer to it. **Pockterm does, on the phone in
your pocket, for free.**

| | What you get | Since |
|---|---|---|
| 🔐 **Sessions** | Hybrid **ML-KEM-768 + X25519** key exchange (`mlkem768x25519-sha256`), the OpenSSH 10 default. An attacker has to break both. | 1.18 |
| 🗝️ **Logins** | **ML-DSA-44 + Ed25519** keys (`ssh-mldsa44-ed25519`), generated on your phone or imported from `ssh-keygen`. | 1.19 |
| 🛡️ **Proof** | A shield on every session: green for post-quantum, grey for classical. Tap it to see the exact algorithm. | 1.18 |
| ⛔ **No excuses** | Turn on **Require Post-quantum** for a host and Pockterm refuses to connect any other way. | 1.18 |

There's nothing to set up. If your server runs OpenSSH 10, connect and look for
the green shield. If it's too old, Pockterm falls back to classical key exchange
and the grey shield tells you so.

It's all Swift, and it's all here to read:
[the key exchange policy](pockterm/SSH/PostQuantum.swift),
[the login keys](pockterm/SSH/MLDSA44Ed25519.swift), and
[the SSH library underneath](https://github.com/jhancock1975/swift-nio-ssh),
which you can use in your own app.

<sub>The fine print: post-quantum key exchange needs iOS 26 and OpenSSH 9.9 or
later on the server. Post-quantum login keys need OpenSSH 10.6.
[Setting up a post-quantum key](#post-quantum-keys) takes a minute. Every
release is in [CHANGELOG.md](CHANGELOG.md).</sub>

## What it does

**Connect**
- SSH with passwords or Ed25519/RSA keys
- Post-quantum user keys (`ssh-mldsa44-ed25519`): generate, import
  (passphrase-protected too) and log in with them
- Post-quantum key exchange (ML-KEM-768 + X25519) with servers running
  OpenSSH 9.9 or later, a shield showing how each session was secured, and a
  per-host "Require Post-quantum" switch
- Host-key verification that warns you if a server's key ever changes
- Multiple live sessions; minimise one and pick it back up from the tab bar
- Configurable keep-alive so idle sessions stay open
- Mosh: turn on Use Mosh for a host and the session survives switching
  between Wi-Fi and cellular, or the phone sleeping. Pockterm starts
  mosh-server over SSH for you; the host only needs mosh installed
- Dropped SSH connections reconnect on their own, back into the same tmux
  session if you were in one

**Big screen**
- Plug in video glasses like VITURE, or a monitor or TV, and the terminal
  fills that screen
- The phone keeps the keyboard and key bar, and shows the session's files
  where the terminal was
- Its own text size for the glasses, a Paste button, and PgUp/PgDn through
  the scrollback

**Transfer**
- Full SFTP browser for any saved host — no extra setup
- Uploads and downloads stream in chunks, so large files don't exhaust memory
- Upload straight from iCloud Drive; save downloads back to Files

**Manage**
- Organise hosts into nested groups that pass down credentials and settings
- Import hosts from an `~/.ssh/config`
- Reusable command snippets
- Generate SSH keys, or import your own, and keep them in the iOS Keychain
- Secure Enclave keys: the private key never leaves the phone, and each use
  asks for Face ID
- Local, remote and dynamic (SOCKS) port forwarding

**AI assistant** *(optional, off by default)*
- Ask about terminal output and get suggested commands
- Bring your own API key: Anthropic, OpenAI, OpenRouter, Hugging Face, Meta (Muse), or Google (Gemini)
- Or run your own model with Ollama or llama.cpp, no key needed
- You're told which provider receives data before anything is sent

## Privacy

No account. No Pockterm servers. No analytics, no tracking, no ads.

Credentials and keys live in the iOS Keychain, and your connection data stays on
your device. The only network traffic is to the servers you configure — plus, if
you deliberately enable the AI assistant, the provider whose key you supplied
(or your own model server).
The code is all here, so you don't have to take my word for any of that.

Full policy: [docs/privacy-policy.md](docs/privacy-policy.md)

## Post-quantum keys

Pockterm makes and uses `ssh-mldsa44-ed25519` keys: a composite of the
post-quantum ML-DSA-44 signature and classical Ed25519, the same key type
`ssh-keygen -t mldsa44-ed25519` creates. A login needs both signatures to
verify, so the key stays safe as long as either algorithm holds.

1. Keychain > + > **Generate Post-Quantum Key**, give it a label.
2. Open the key and Copy or Share its public key.
3. Append it to `~/.ssh/authorized_keys` on the server.
4. Pick the key in the host's credentials and connect.

Keys from `ssh-keygen` import through Keychain > + > Import Existing Key,
passphrase-protected ones included. The server must accept the key type;
OpenSSH 10.6 does by default (`ssh -Q key | grep mldsa` shows whether yours
knows it).

Why not the Secure Enclave: Apple does not currently support ML-DSA-44 or
Ed25519 there (it offers only ML-DSA-65 and ML-DSA-87). Pockterm keeps these
keys in the Keychain instead, on this device only, available only while it is
unlocked and never synced to iCloud.

The implementation calls BoringSSL's ML-DSA, which ships inside the
swift-crypto package Pockterm already uses: no new dependency. Design notes:
[docs/superpowers/specs/2026-12-21-mldsa44-keys-design.md](docs/superpowers/specs/2026-12-21-mldsa44-keys-design.md).

## Requirements

iOS 18.0 or later, on iPhone or iPad. The post-quantum key exchange needs
iOS 26 or later; on older systems Pockterm uses the classical one.

## Building from source

### What you need

- A Mac with **Xcode 26.5 or later**. I build it with Xcode 27.0. The test
  target needs the iOS 26.5 SDK, which is where that floor comes from.
- Nothing else. There are no CocoaPods, no Homebrew packages and no build
  scripts to run first. Xcode fetches the twelve Swift packages itself; they're
  pinned in
  [`Package.resolved`](pockterm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
- An Apple developer account **only** if you want it on a real iPhone. The
  simulator needs no account and no signing changes.

### Run it in the simulator

```bash
git clone https://github.com/jhancock1975/pockterm.git
cd pockterm
open pockterm.xcodeproj
```

1. Wait for Xcode to finish fetching the packages. It takes a minute or so the
   first time.
2. Pick any iPhone simulator from the destination menu at the top of the window.
3. Press **⌘R**.

The first build fails with *Plugin "SwiftTermBuildInfoPlugin" from package
"SwiftTerm" must be enabled before it can be used.* That's a build plugin inside
[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the terminal emulator.
All it does is stamp SwiftTerm's own git tag and commit into a generated Swift
file. Click the error in the Issue navigator, click **Trust & Enable** in the
dialog that opens, and press **⌘R** again.

### Or build from the command line

```bash
xcodebuild build -project pockterm.xcodeproj -scheme pockterm \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation

xcrun simctl boot 'iPhone 17'
open -a Simulator
xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/pockterm.app
xcrun simctl launch booted John-Hancock.pockterm
```

`-skipPackagePluginValidation` is the command-line version of clicking
**Trust & Enable**. There's no other way past that prompt when running
headless. Use any simulator name that `xcrun simctl list devices available`
shows you.

From a clean clone, with nothing cached, that build takes about 40 seconds on
my M5 Max.

### Try it against a real server

The simulator shares the Mac's network, so the quickest server to hand is the
Mac itself. Turn on **System Settings → General → Sharing → Remote Login**, then
add a host in Pockterm with `localhost`, port `22`, and your Mac username and
password. `htop`, `vim` and `tmux` on your own Mac are a good test of the
terminal.

### Run it on your own iPhone

1. **Xcode → Settings → Accounts**: add your Apple ID. A free account works, but
   the app then stops launching after seven days until you build it again.
2. Select the **pockterm** target, then **Signing & Capabilities**:
   - **Team**: pick yours.
   - **Bundle Identifier**: change `John-Hancock.pockterm` to something of your
     own, such as `com.yourname.pockterm`. The original belongs to my team, and
     Xcode won't sign it for anyone else's.
3. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode**,
   connect it, and pick it as the destination.
4. Press **⌘R**. With a free account, the first launch is blocked until you
   trust your certificate in **Settings → General → VPN & Device Management**.

Please keep your team and bundle identifier changes out of any pull request.

### Run the tests

```bash
scripts/test.sh --build   # compile, then run the unit tests (~2 min cold)
scripts/test.sh           # re-run against the last build (seconds)
```

The tests use Swift Testing. The script exists because
plain `xcodebuild test` often hangs for ten minutes *after* the tests have
finished. It spots that, and it fails a stuck test in about a minute instead of
waiting for iOS's ten-minute watchdog. Trust its **exit status**, not the output: pipe
it through `tail` and a failure reads as a pass.

It runs on a simulator called *iPhone 17*. If you don't have one:

```bash
TEST_DESTINATION='platform=iOS Simulator,name=iPhone 16' scripts/test.sh --build
```

## How it's put together

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.svg">
  <img src="docs/images/architecture-light.svg" alt="Four feature columns (Terminal, Files, Port forwarding, AI assistant), each going from a SwiftUI screen to a model to a service. The SSH services get credentials from HostConnection, which reads hosts from SwiftData and secrets from the Keychain. SwiftTerm, Citadel, swift-nio-ssh, SwiftNIO and swift-crypto sit underneath.">
</picture>

The terminal is the part that took the most work. Here's what happens to the
bytes:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/terminal-data-flow-dark.svg">
  <img src="docs/images/terminal-data-flow-light.svg" alt="Connecting: HostConnection, then SSHEngine.connect, then the host-key check, then openShell at the real terminal size. After that, keystrokes go from SwiftTerm's TerminalView through TerminalSession and SSHEngine to the server, and output comes back through SSHEngine and MarginModeFilter into TerminalView.">
</picture>

The diagrams are generated. Edit `scripts/build-diagrams` and re-run it rather
than editing the SVGs.

### Where things are

| Path | What's in it |
|---|---|
| `pockterm/App` | App entry point, root tab bar, and `AppContainer`, which wires SwiftData and the Keychain together |
| `pockterm/Features/` | One folder per screen: SwiftUI views and the models behind them |
| `pockterm/Features/Terminal` | Sessions, the key bar, themes, zoom, keep-alive, and `MarginModeFilter` |
| `pockterm/Features/Glasses` | Glasses mode: the external-display scene, what it shows, and the keyboard proxy that types into a terminal on another screen |
| `pockterm/SSH` | `SSHEngine`, credential resolution, host-key checks |
| `pockterm/SFTP` | `SFTPService` and the transfer queue |
| `pockterm/Forwarding` | Local, remote and SOCKS5 forwarding on SwiftNIO |
| `pockterm/Vault` | `SecretStore` (Keychain in the app, in-memory in tests), known hosts, settings inherited through groups |
| `pockterm/Crypto` | Ed25519 key generation, and importing OpenSSH-format private keys |
| `pockterm/Model` | SwiftData models |
| `pockterm/AI` | Provider clients, streaming decoder, agent loop, command risk classifier |
| `pockterm/Import` | `~/.ssh/config` parser |
| `pockterm/Localizable.xcstrings` | Every UI string, in all 15 languages |
| `pocktermTests/` | Unit tests |
| `scripts/` | Test runner, dependency audit, and the generators for the website, manual and these diagrams |
| `docs/` | Backlog, dependency policy, privacy policy, and the design notes each feature started from |

Built on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for terminal
emulation and [Citadel](https://github.com/orlandos-nl/Citadel) for SSH.

### Open source that came out of this

You can use these in your own Swift app:

- **[Our swift-nio-ssh fork](https://github.com/jhancock1975/swift-nio-ssh):**
  Apple's SSH library with post-quantum key exchange and pluggable algorithms.
  The key exchange is adapted from
  [@Wellz26's proposal to Apple](https://github.com/apple/swift-nio-ssh/pull/235).
- **[Our Citadel fork](https://github.com/jhancock1975/Citadel):** Citadel on
  current crypto libraries, with an SFTP hang fixed and Mac Catalyst support.
- **In this repo, Apache 2.0:** post-quantum `ssh-mldsa44-ed25519` keys and a
  mosh client, both in Swift.
- **[A fix in SwiftTerm](https://github.com/migueldeicaza/SwiftTerm/pull/707)**
  for screens garbled by Insert and Delete Line, merged upstream.

## Contributing

Bug reports and pull requests are welcome, through
[Issues](https://github.com/jhancock1975/pockterm/issues).

- **Run `scripts/test.sh --build` before you open a PR**, and add a test for
  whatever you fixed if it can be tested without a network.
- **Adding a dependency is a big deal here.** This app holds people's server
  credentials and private keys, so every package has to come from a source
  someone has vetted. Read [docs/dependency-policy.md](docs/dependency-policy.md)
  first. `scripts/routine-update` enforces it.
- New UI strings go in `Localizable.xcstrings`. If you can't translate them,
  leave them in English and I'll sort out the other fourteen.

Muse, Meta's AI agent, is a contributor: it added the Meta (Muse) AI
provider (#33) and the Get an API key links (#35), and it helps with release
announcements.

## Status

Free, and staying that way. Actively developed — see
[CHANGELOG.md](CHANGELOG.md) for what each release changed,
[docs/backlog.md](docs/backlog.md) for what's next, and
[Issues](https://github.com/jhancock1975/pockterm/issues) for bugs and requests.

## Licence

Apache License 2.0 — see [LICENSE](LICENSE). Third-party components and their
licences are listed in [NOTICE](NOTICE); all are Apache-2.0 or MIT.
