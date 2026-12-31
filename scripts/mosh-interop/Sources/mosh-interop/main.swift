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
let term = Terminal(delegate: sink, options: TerminalOptions(cols: 80, rows: 24, scrollback: Int(ProcessInfo.processInfo.environment["SCROLLBACK"] ?? "0") ?? 0))
// Without SCROLLBACK, scrollback is switched off the way the app does it
// for a mosh session (changeScrollback(nil), not a zero-line scrollback).
if ProcessInfo.processInfo.environment["SCROLLBACK"] == nil { term.changeScrollback(nil) }
let client = try MoshClient(host: "127.0.0.1", port: port, key: key)
client.simulatedLoss = loss
let lock = NSLock()
var diffs = 0
client.onHostBytes = { b in lock.lock(); term.feed(byteArray: [UInt8](b)); diffs += 1; lock.unlock() }
client.start(columns: 80, rows: 24)

var rows = 24
let statusOn = ProcessInfo.processInfo.environment["STATUS"] == "1"
func ours() -> [String] {
    lock.lock(); defer { lock.unlock() }
    return (0..<(statusOn ? rows - 1 : rows)).map { var s = term.getLine(row: $0)?.translateToString(trimRight: true) ?? ""; while s.hasSuffix(" ") { s.removeLast() }; return s }
}
func oracle() -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/tmux")
    p.arguments = ["-L", socket, "capture-pane", "-p", "-t", "interop"]
    let pipe = Pipe(); p.standardOutput = pipe
    try! p.run(); p.waitUntilExit()
    let screenRows = statusOn ? rows - 1 : rows
    var rows = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .components(separatedBy: "\n").map { s -> String in
            var s = s; while s.hasSuffix(" ") { s.removeLast() }; return s }
    if rows.last == "" { rows.removeLast() }
    while rows.count < screenRows { rows.append("") }
    return Array(rows.prefix(screenRows))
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
// RESIZE=1: from round 6 on, change size while the output is in flight, as
// the phone does when its keyboard comes and goes.
let sizes = [(60, 18), (80, 24), (52, 30), (80, 24), (71, 20)]
let resizing = ProcessInfo.processInfo.environment["RESIZE"] == "1"
for i in 1...10 {
    let t = Date()
    client.send(Data("clear; head -c \(600 * i) /dev/urandom | base64; echo R\(i)-$((\(i)*1000+7))\r".utf8))
    if resizing && i > 5 {
        Thread.sleep(forTimeInterval: 0.03)
        let (c, r) = sizes[i - 6]
        lock.lock(); term.resize(cols: c, rows: r); term.trimRowsToWidth(); rows = r; lock.unlock()
        client.resize(columns: c, rows: r)
        print("resized to \(c)x\(r)")
    }
    let (hit, bad) = converge("R\(i)-\(i*1000+7)", 20)
    if hit { ok += 1 }
    print("round \(i):", hit ? "screens match" : "MISMATCH \(bad) rows", String(format: "%.0f ms", Date().timeIntervalSince(t) * 1000))
    if i == 5 { client.roam(); print("roamed") }
}
print("loss \(loss): \(ok)/10 matched, diffs applied \(diffs)")

// KEYBOARD=1: a full screen of output, then the rows grow and shrink back
// with nothing new printed, as when the phone's keyboard is hidden and
// shown again. Compared with tmux after each step.
if ProcessInfo.processInfo.environment["KEYBOARD"] == "1" {
    // The app's own sizes on an iPhone Pro Max: 52 columns, 32 rows with
    // the keyboard up, 54 with it hidden.
    lock.lock(); term.resize(cols: 52, rows: 32); term.trimRowsToWidth(); rows = 32; lock.unlock()
    client.resize(columns: 52, rows: 32)
    Thread.sleep(forTimeInterval: 1)
    client.send(Data("clear; echo STAGE-1 pty=$(stty size); seq 1 80\r".utf8))
    print("keyboard 0:", converge("80", 10).0 ? "match" : "MISMATCH")
    // ANIMATE=1: pass through the in-between sizes a keyboard animation
    // lays out, 16 ms apart.
    let animate = ProcessInfo.processInfo.environment["ANIMATE"] == "1"
    var current = 32
    for (n, r) in [(1, 54), (2, 32)] {
        let steps = animate ? Array(stride(from: current, through: r, by: r > current ? 3 : -3)).dropFirst() + [r] : [r]
        for step in steps {
            lock.lock(); term.resize(cols: 52, rows: step); term.trimRowsToWidth(); rows = step; lock.unlock()
            client.resize(columns: 52, rows: step)
            if animate { Thread.sleep(forTimeInterval: 0.016) }
        }
        current = r
        Thread.sleep(forTimeInterval: 3)
        print("keyboard \(n) rows=\(r):", converge("80", 5).0 ? "match" : "MISMATCH")
    }
    client.send(Data("clear; echo STAGE-4 pty=$(stty size); seq 1 81\r".utf8))
    Thread.sleep(forTimeInterval: 1)
    print("keyboard 3:", converge("81", 5).0 ? "match" : "MISMATCH")
}

// LONGLINES=1: at the phone's size, lines up to several screens wide, as
// `pgrep -fl` prints for browser processes.
if ProcessInfo.processInfo.environment["LONGLINES"] == "1" {
    lock.lock(); term.resize(cols: 61, rows: 31); term.trimRowsToWidth(); rows = 31; lock.unlock()
    client.resize(columns: 61, rows: 31)
    Thread.sleep(forTimeInterval: 1)
    for i in 1...8 {
        client.send(Data("python3 -c \"import random; random.seed(\(i)); [print(str(n)+' '+''.join(random.choice('abcdefgh-=,/') for _ in range(random.randint(5, 700)))) for n in range(40)]\"; echo LL-$((\(i)*11))\r".utf8))
        let (hit, _) = converge("LL-\(i*11)", 10)
        print("longlines \(i):", hit ? "match" : "MISMATCH")
    }
}

// FLIP=1: the keyboard going down and up again in quick succession while
// long lines are still printing, at the phone's size.
if ProcessInfo.processInfo.environment["FLIP"] == "1" {
    func size(_ r: Int) { lock.lock(); term.resize(cols: 60, rows: r); term.trimRowsToWidth(); rows = r; lock.unlock(); client.resize(columns: 60, rows: r) }
    size(31)
    Thread.sleep(forTimeInterval: 1)
    var gen = SystemRandomNumberGenerator()
    for i in 1...8 {
        client.send(Data("python3 -c \"import random,time; random.seed(\(i)); [print(str(n)+' '+''.join(random.choice('abcdefgh-=,/') for _ in range(random.randint(5, 300))), flush=True) or time.sleep(0.01) for n in range(60)]\"; echo FL-$((\(i)*13))\r".utf8))
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: Double.random(in: 0.02...0.3, using: &gen))
            size([54, 53].randomElement(using: &gen)!)
            Thread.sleep(forTimeInterval: Double.random(in: 0.02...0.3, using: &gen))
            size(31)
        }
        let (hit, _) = converge("FL-\(i*13)", 10)
        print("flip \(i):", hit ? "match" : "MISMATCH")
    }
}

// STREAM=1: six seconds of steady redraws, as a full-screen program makes
// them. Reports how often our screen changed and its longest standstill,
// which a missing ack shows up in (#65).
if ProcessInfo.processInfo.environment["STREAM"] == "1" {
    let script = FileManager.default.temporaryDirectory.appendingPathComponent("\(socket)-stream.py")
    try! """
        import sys, time
        end = time.time() + 6
        n = 0
        while time.time() < end:
            n += 1
            sys.stdout.write("\\033[H" + "".join(str(n * k).ljust(70, ".") + "\\r\\n" for k in range(1, 20)))
            sys.stdout.flush()
            time.sleep(0.01)
        """.write(to: script, atomically: true, encoding: .utf8)
    var stamps: [Date] = []
    client.onHostBytes = { b in
        lock.lock(); term.feed(byteArray: [UInt8](b)); stamps.append(Date()); lock.unlock()
    }
    client.send(Data("clear; python3 \(script.path); echo ST-$((7*11))\r".utf8))
    Thread.sleep(forTimeInterval: 0.5)
    let from = Date()
    Thread.sleep(forTimeInterval: 5)
    let to = Date()
    lock.lock(); let seen = stamps.filter { $0 >= from && $0 <= to }; lock.unlock()
    let marks = [from] + seen + [to]
    let gap = zip(marks.dropFirst(), marks).map { $0.timeIntervalSince($1) }.max()!
    print("stream: \(seen.count) screen updates in 5 s, longest standstill", String(format: "%.0f ms", gap * 1000))
    print("stream end:", converge("ST-77", 15).0 ? "match" : "MISMATCH")
    try? FileManager.default.removeItem(at: script)
}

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
