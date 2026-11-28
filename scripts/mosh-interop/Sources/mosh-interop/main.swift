import Foundation
import SwiftTerm

final class Sink: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}

let args = CommandLine.arguments
let port = UInt16(args[1])!, key = MoshKey.decode(args[2])!
let loss = Double(args[3]) ?? 0
let socket = args[4]
let sink = Sink()
let term = Terminal(delegate: sink, options: TerminalOptions(cols: 80, rows: 24, scrollback: 0))
let client = try MoshClient(host: "127.0.0.1", port: port, key: key)
client.simulatedLoss = loss
let lock = NSLock()
var diffs = 0
client.onHostBytes = { b in lock.lock(); term.feed(byteArray: [UInt8](b)); diffs += 1; lock.unlock() }
client.start(columns: 80, rows: 24)

func ours() -> [String] {
    lock.lock(); defer { lock.unlock() }
    return (0..<24).map { var s = term.getLine(row: $0)?.translateToString(trimRight: true) ?? ""; while s.hasSuffix(" ") { s.removeLast() }; return s }
}
func oracle() -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/tmux")
    p.arguments = ["-L", socket, "capture-pane", "-p", "-t", "interop"]
    let pipe = Pipe(); p.standardOutput = pipe
    try! p.run(); p.waitUntilExit()
    var rows = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .components(separatedBy: "\n").map { s -> String in
            var s = s; while s.hasSuffix(" ") { s.removeLast() }; return s }
    if rows.last == "" { rows.removeLast() }
    while rows.count < 24 { rows.append("") }
    return Array(rows.prefix(24))
}
/// Wait until the marker is on the tmux screen and ours matches it.
func converge(_ marker: String, _ secs: Double) -> (Bool, Int) {
    let end = Date().addingTimeInterval(secs)
    var o: [String] = [], s: [String] = []
    while Date() < end {
        o = oracle(); s = ours()
        if o.contains(where: { $0.contains(marker) }) && o == s { return (true, 0) }
        Thread.sleep(forTimeInterval: 0.05)
    }
    let bad = zip(o, s).filter { $0 != $1 }.count
    for (i, (a, b)) in zip(o, s).enumerated() where a != b { print("  row \(i) tmux:\(a.debugDescription)\n         ours:\(b.debugDescription)") }
    return (false, bad)
}
Thread.sleep(forTimeInterval: 1)
var ok = 0
var failed = false
for i in 1...10 {
    let t = Date()
    client.send(Data("clear; head -c \(600 * i) /dev/urandom | base64; echo R\(i)-$((\(i)*1000+7))\r".utf8))
    let (hit, bad) = converge("R\(i)-\(i*1000+7)", 20)
    if hit { ok += 1 }
    print("round \(i):", hit ? "screens match" : "MISMATCH \(bad) rows", String(format: "%.0f ms", Date().timeIntervalSince(t) * 1000))
    if i == 5 { client.roam(); print("roamed") }
}
print("loss \(loss): \(ok)/10 matched, diffs applied \(diffs)")
failed = ok != 10

// Ending the session: by the shell exiting (the server tells us), or by us
// (the server must acknowledge and go away).
let mode = args.count > 5 ? args[5] : "exit"
let ended = DispatchSemaphore(value: 0)
if mode == "exit" {
    client.onClosed = { ended.signal() }
    client.send(Data("exit\r".utf8))
    let got = ended.wait(timeout: .now() + 10) == .success
    print("shell exit reported:", got)
    if !got { failed = true }
} else {
    let t = Date()
    client.shutdown { ended.signal() }
    _ = ended.wait(timeout: .now() + 10)
    print(String(format: "shutdown finished in %.0f ms", Date().timeIntervalSince(t) * 1000))
}
Thread.sleep(forTimeInterval: 1)
exit(failed ? 1 : 0)
