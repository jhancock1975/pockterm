import Foundation

/// Starting a mosh session: run `mosh-server new` over the host's ordinary
/// SSH login and read back the UDP port and session key it prints.
nonisolated enum MoshBootstrap {
    struct Session: Equatable, Sendable {
        var port: UInt16
        var key: Data
    }

    enum Failure: LocalizedError, Equatable {
        case serverNotInstalled
        case noUTF8Locale
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case .serverNotInstalled:
                String(localized: "mosh-server isn't installed on this host. Install the mosh package there, or turn off Mosh for this host.")
            case .noUTF8Locale:
                String(localized: "mosh-server needs a UTF-8 locale on this host, and none was found.")
            case .unexpected(let output):
                String(localized: "mosh-server didn't start: \(output)")
            }
        }
    }

    static let notFoundMarker = "POCKTERM-NO-MOSH-SERVER"

    /// The shell command. Non-interactive SSH often has a short PATH that
    /// misses Homebrew and ~/.local, so a few usual places are tried too.
    /// `idleTimeout` (seconds, 0 = never) makes the server quit after that
    /// long without hearing from us. Without it, a session iOS killed in the
    /// background leaves mosh-server waiting on the host forever.
    static func command(locale: String, portRange: String? = nil,
                        idleTimeout: Int = 0) -> String {
        let search = #"M=$(command -v mosh-server 2>/dev/null); "#
            + #"for d in /opt/homebrew/bin /usr/local/bin /snap/bin "$HOME/.local/bin" "$HOME/bin"; do "#
            + #"[ -n "$M" ] && break; [ -x "$d/mosh-server" ] && M="$d/mosh-server"; done; "#
            + #"[ -n "$M" ] || { echo \#(notFoundMarker); exit 127; }; "#
        var args = idleTimeout > 0 ? "MOSH_SERVER_NETWORK_TMOUT=\(idleTimeout) " : ""
        args += "\"$M\" new -s -c 256 -l LANG=\(locale)"
        if let portRange, let ports = Self.portRange(portRange) {
            args += " -p \(ports)"
        }
        return search + args
    }

    /// A host's UDP Ports setting as mosh-server's `-p` takes it: one port
    /// ("60001") or a range ("60001:60010"; a dash works too). nil for an
    /// empty or invalid setting, which leaves mosh-server's own 60000–61000.
    static func portRange(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespaces)
            .split(separator: /\s*[:\-–]\s*/, omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        let ports = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let n = Int(part),
                  (1...65535).contains(n) else { return nil }
            return n
        }
        guard ports.count == parts.count, ports.first! <= ports.last! else { return nil }
        return ports.count == 1 || ports[0] == ports[1] ? "\(ports[0])" : "\(ports[0]):\(ports[1])"
    }

    /// Locales to try, in order: the common one, then the one every modern
    /// Linux has even when no others are generated.
    static let locales = ["en_US.UTF-8", "C.UTF-8"]

    static func parse(_ output: String) throws -> Session {
        for line in output.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ")
            guard words.count >= 4, words[0] == "MOSH", words[1] == "CONNECT",
                  let port = UInt16(words[2]), port > 0,
                  let key = MoshKey.decode(String(words[3]))
            else { continue }
            return Session(port: port, key: key)
        }
        if output.contains(notFoundMarker) { throw Failure.serverNotInstalled }
        if output.contains("UTF-8") && output.lowercased().contains("locale") {
            throw Failure.noUTF8Locale
        }
        let gist = output.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("[exit status") && !$0.contains("Copyright")
                && !$0.contains("License GPL") && !$0.contains("free software") }
            .prefix(3).joined(separator: " ")
        throw Failure.unexpected(gist.isEmpty ? String(localized: "no output") : gist)
    }

    /// Runs the server over an already-connected SSH engine.
    static func start(over engine: SSHEngine, portRange: String? = nil,
                      idleTimeout: Int = 0) async throws -> Session {
        var lastError: Error = Failure.noUTF8Locale
        for locale in locales {
            let output = try await engine.exec(command(locale: locale, portRange: portRange,
                                                         idleTimeout: idleTimeout))
            do { return try parse(output) } catch Failure.noUTF8Locale {
                lastError = Failure.noUTF8Locale
                continue
            }
        }
        throw lastError
    }
}
