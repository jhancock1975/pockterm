import SwiftUI
import UIKit
import GameController
import Observation
import SwiftTerm

/// One key of the keyboard drawn on the glasses.
struct GlassesKeyDef: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Types `normal`, or `shifted` while Shift is latched.
        case text(normal: String, shifted: String)
        case esc, tab, backspace, left, down, up, right
        case enter, shift, ctrl, meta, hide
        /// Puts this keyboard away and brings up the phone's.
        case phone
    }

    let id: String
    let kind: Kind
    /// Width relative to a plain key.
    let weight: CGFloat

    static func text(_ normal: String, _ shifted: String, weight: CGFloat = 1) -> GlassesKeyDef {
        GlassesKeyDef(id: normal == " " ? "space" : normal, kind: .text(normal: normal, shifted: shifted), weight: weight)
    }

    static func letter(_ c: String) -> GlassesKeyDef { text(c, c.uppercased()) }

    static func named(_ id: String, _ kind: Kind, _ weight: CGFloat = 1) -> GlassesKeyDef {
        GlassesKeyDef(id: id, kind: kind, weight: weight)
    }

    /// The key bar's own key for this one, when it is one of its keys: the
    /// bytes it sends are the key bar's.
    var barKey: KeyBarKey? {
        switch kind {
        case .esc: return .esc
        case .tab: return .tab
        case .backspace: return .backspace
        case .left: return .left
        case .down: return .down
        case .up: return .up
        case .right: return .right
        default: return nil
        }
    }

    /// Held keys repeat, as on the key bar.
    var repeats: Bool { barKey?.repeats ?? false }
}

/// The geometry and keys of the glasses keyboard, with no drawing: a standard
/// US keyboard (so every printable ASCII character is a key, or Shift and a
/// key), plus Esc, Tab, Ctrl, Meta, arrows and a key to put it away. The rows
/// are equal in height and fill the width, so which key a point is over is
/// plain arithmetic, and the same on any display.
enum GlassesKeyboardLayout {
    /// The keyboard's share of the glasses' height.
    static let heightFraction: CGFloat = 0.4

    static let rows: [[GlassesKeyDef]] = [
        [.text("`", "~"), .text("1", "!"), .text("2", "@"), .text("3", "#"), .text("4", "$"),
         .text("5", "%"), .text("6", "^"), .text("7", "&"), .text("8", "*"), .text("9", "("),
         .text("0", ")"), .text("-", "_"), .text("=", "+"), .named("backspace", .backspace, 1.7)],
        [.named("tab", .tab, 1.5)]
            + "qwertyuiop".map { .letter(String($0)) }
            + [.text("[", "{"), .text("]", "}"), .text("\\", "|")],
        "asdfghjkl".map { .letter(String($0)) }
            + [.text(";", ":"), .text("'", "\""), .named("return", .enter, 2.2)],
        [.named("shift", .shift, 2.4)]
            + "zxcvbnm".map { .letter(String($0)) }
            + [.text(",", "<"), .text(".", ">"), .text("/", "?"), .named("up", .up)],
        [.named("esc", .esc, 1.3), .named("ctrl", .ctrl, 1.3), .named("meta", .meta, 1.3),
         .text(" ", " ", weight: 4.0),
         .named("left", .left), .named("down", .down), .named("right", .right),
         .named("phone", .phone, 2.6), .named("hide", .hide, 1.4)],
    ]

    static func width(of row: [GlassesKeyDef]) -> CGFloat { row.reduce(0) { $0 + $1.weight } }

    /// The key at (`fx`, `fy`), both 0...1 across the keyboard.
    static func key(atX fx: CGFloat, y fy: CGFloat) -> GlassesKeyDef? {
        guard (0...1).contains(fx), (0...1).contains(fy) else { return nil }
        let row = rows[min(Int(fy * CGFloat(rows.count)), rows.count - 1)]
        let target = fx * width(of: row)
        var edge: CGFloat = 0
        for key in row {
            edge += key.weight
            if target < edge { return key }
        }
        return row.last
    }

    /// Where a key's middle is, 0...1 across the keyboard.
    static func center(of id: String) -> CGPoint? {
        for (r, row) in rows.enumerated() {
            var edge: CGFloat = 0
            for key in row {
                if key.id == id {
                    return CGPoint(x: (edge + key.weight / 2) / width(of: row),
                                   y: (CGFloat(r) + 0.5) / CGFloat(rows.count))
                }
                edge += key.weight
            }
        }
        return nil
    }
}

extension Notification.Name {
    /// The glasses' keyboard asks for the phone's (Mouse Mode or the trackpad's
    /// proxy answers, whichever holds the phone's keyboard).
    static let glassesShowPhoneKeyboard = Notification.Name("pockterm.glassesShowPhoneKeyboard")
    /// ...and the phone's keyboard is to go away, for the glasses' to come up.
    static let glassesHidePhoneKeyboard = Notification.Name("pockterm.glassesHidePhoneKeyboard")
}

/// Which keyboard the Keyboard button opens: the one the user last switched to.
enum GlassesKeyboardChoice: String {
    case glasses, phone

    static let key = "glassesKeyboardPreference"

    /// What the user picked, if they have.
    static var picked: GlassesKeyboardChoice? {
        UserDefaults.standard.string(forKey: key).flatMap(GlassesKeyboardChoice.init)
    }

    /// With no pick: the glasses' own in Mouse Mode (the phone's covers the
    /// mouse's surface), the phone's with the trackpad.
    static func preferred(inMouseMode: Bool) -> GlassesKeyboardChoice {
        picked ?? (inMouseMode ? .glasses : .phone)
    }
}

/// The keyboard drawn on the glasses, for people with display glasses, a
/// Bluetooth mouse and no hardware keyboard: the phone's own keyboard sits
/// where the mouse's clicks land, and wearing the glasses means never looking
/// at it. The keys are pressed with the glasses pointer (`GlassesPointer`).
@MainActor @Observable
final class GlassesScreenKeyboard {
    static let shared = GlassesScreenKeyboard()

    /// Whether it's showing on the glasses.
    var isUp = false {
        didSet {
            guard !isUp else { syncModifiers(); return }
            stopRepeat()
            pressedID = nil
        }
    }
    /// Mouse Mode is up on the phone (the glasses' second keyboard control
    /// isn't needed then: the Keyboard button does it).
    var mouseModeUp = false
    var pressedID: String?
    private(set) var shift = false
    private(set) var ctrl = false
    private(set) var meta = false

    @ObservationIgnored private var repeatDelay: Task<Void, Never>?
    @ObservationIgnored private var repeatTimer: Timer?
    @ObservationIgnored private var lastKey: (id: String, time: TimeInterval)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var now: () -> TimeInterval = { CACurrentMediaTime() }
    /// The terminal the keys type into: the one on the glasses.
    @ObservationIgnored var terminal: () -> TerminalView? = { GlassesPointer.shared.target }

    /// A hardware keyboard is attached, which the keyboard on the glasses
    /// isn't for. UI tests say `-fakeHardwareKeyboard YES|NO`.
    static var hardwareKeyboardAttached: Bool {
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakeHardwareKeyboard") {
            return ["YES", "1", "true"].contains(fake)
        }
        #endif
        return GCKeyboard.coalesced != nil
    }

    init() {
        #if DEBUG
        // UI tests: start with no pick (`-resetGlassesKeyboardPreference YES`).
        if UserDefaults.standard.bool(forKey: "resetGlassesKeyboardPreference") {
            UserDefaults.standard.removeObject(forKey: GlassesKeyboardChoice.key)
        }
        #endif
        // SwiftTerm posts these when a latched modifier is used up.
        for name in ["SwiftTerm.TerminalView.controlModifierReset", "SwiftTerm.TerminalView.metaModifierReset"] {
            observers.append(NotificationCenter.default.addObserver(
                forName: Notification.Name(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { GlassesScreenKeyboard.shared.syncModifiers() }
            })
        }
    }

    func toggle() { isUp.toggle() }

    /// The user's pick, from the glasses' Phone Keyboard key.
    func switchToPhone() {
        UserDefaults.standard.set(GlassesKeyboardChoice.phone.rawValue, forKey: GlassesKeyboardChoice.key)
        isUp = false
        NotificationCenter.default.post(name: .glassesShowPhoneKeyboard, object: nil)
    }

    /// The user's pick, from the phone's key bar or the Screen Keyboard button.
    func switchToGlasses() {
        UserDefaults.standard.set(GlassesKeyboardChoice.glasses.rawValue, forKey: GlassesKeyboardChoice.key)
        NotificationCenter.default.post(name: .glassesHidePhoneKeyboard, object: nil)
        isUp = true
    }

    private func syncModifiers() {
        ctrl = terminal()?.controlModifier ?? false
        meta = terminal()?.metaModifier ?? false
    }

    // MARK: Pointer

    /// A click at (`fx`, `fy`) across the keyboard.
    func pointerDown(x fx: CGFloat, y fy: CGFloat) {
        guard let key = GlassesKeyboardLayout.key(atX: fx, y: fy) else { return }
        // The same click can arrive twice (as a mouse button and as a touch
        // from the phone's pointer): one key, not two.
        let time = now()
        if let last = lastKey, last.id == key.id, time - last.time < 0.1 { return }
        lastKey = (key.id, time)
        press(key)
    }

    func pointerUp() {
        stopRepeat()
        // A key stays lit for a beat even for the quickest click.
        let released = pressedID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            if self?.pressedID == released { self?.pressedID = nil }
        }
    }

    // MARK: Keys

    private func press(_ key: GlassesKeyDef) {
        pressedID = key.id
        stopRepeat()
        if key.repeats {
            repeatDelay = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                    MainActor.assumeIsolated { self?.send(key) }
                }
            }
        }
        send(key)
    }

    private func stopRepeat() {
        repeatDelay?.cancel()
        repeatDelay = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    /// What a key does: the key bar's own bytes for its keys, and typed text
    /// through `insertText`, which is where a latched Ctrl or Meta applies.
    func send(_ key: GlassesKeyDef) {
        switch key.kind {
        case .hide:
            isUp = false
            return
        case .phone:
            switchToPhone()
            return
        case .shift:
            shift.toggle()
            return
        case .ctrl:
            terminal()?.controlModifier.toggle()
            syncModifiers()
            return
        case .meta:
            terminal()?.metaModifier.toggle()
            syncModifiers()
            return
        default:
            break
        }
        guard let terminal = terminal() else { return }
        switch key.kind {
        case .text(let normal, let shifted):
            terminal.insertText(shift ? shifted : normal)
            shift = false
        case .enter:
            terminal.send([0x0d])
        default:
            if let bytes = key.barKey?.bytes(applicationCursor: terminal.getTerminal().applicationCursor) {
                terminal.send(bytes)
            }
        }
        syncModifiers()
    }

    // MARK: Test support

    #if DEBUG
    /// Where every key is on the phone's screen, as fractions of it, for UI
    /// tests (they can't see the glasses): `char: [x, y, needsShift]`, plus
    /// the named keys. `phone` maps a point on the glasses (0...1) to the
    /// phone's pointer position that reaches it.
    static func debugMap(phone: (CGPoint) -> CGPoint) -> String {
        var map: [String: [Double]] = [:]
        let height = GlassesKeyboardLayout.heightFraction
        for row in GlassesKeyboardLayout.rows {
            for key in row {
                guard let c = GlassesKeyboardLayout.center(of: key.id) else { continue }
                let p = phone(CGPoint(x: c.x, y: (1 - height) + c.y * height))
                switch key.kind {
                case .text(let normal, let shifted):
                    map[normal == " " ? "space" : normal] = [p.x, p.y, 0]
                    if shifted != normal { map[shifted] = [p.x, p.y, 1] }
                default:
                    map[key.id] = [p.x, p.y, 0]
                }
            }
        }
        let data = (try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
    #endif
}

/// The keys, laid out in equal rows across the bottom 40% of the glasses.
struct GlassesKeyboardView: View {
    let model: GlassesScreenKeyboard

    var body: some View {
        GeometryReader { geo in
            let rowHeight = geo.size.height / CGFloat(GlassesKeyboardLayout.rows.count)
            VStack(spacing: 0) {
                ForEach(Array(GlassesKeyboardLayout.rows.enumerated()), id: \.offset) { _, row in
                    let unit = geo.size.width / GlassesKeyboardLayout.width(of: row)
                    HStack(spacing: 0) {
                        ForEach(row) { key in
                            keyCap(key, shifted: model.shift)
                                .frame(width: unit * key.weight, height: rowHeight)
                        }
                    }
                }
            }
        }
        .background(Color(white: 0.08))
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) }
        .allowsHitTesting(false)
        .accessibilityIdentifier("glasses-screen-keyboard")
    }

    private func keyCap(_ key: GlassesKeyDef, shifted: Bool) -> some View {
        let lit = model.pressedID == key.id
            || (key.kind == .shift && model.shift)
            || (key.kind == .ctrl && model.ctrl)
            || (key.kind == .meta && model.meta)
        return ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(lit ? Color(red: 0.25, green: 0.82, blue: 0.50) : Color(white: 0.2))
            RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25), lineWidth: 1)
            label(key, shifted: shifted)
                .foregroundStyle(lit ? Color.black : Color.white)
        }
        .padding(3)
    }

    @ViewBuilder
    private func label(_ key: GlassesKeyDef, shifted: Bool) -> some View {
        switch key.kind {
        case .text(let normal, let upper):
            if normal == " " {
                Image(systemName: "space").font(.system(size: 30, weight: .medium))
            } else {
                Text(verbatim: shifted ? upper : normal)
                    .font(.system(size: 34, weight: .medium, design: .monospaced))
            }
        case .esc: Text(verbatim: "esc").font(.system(size: 26, weight: .semibold))
        case .ctrl: Text(verbatim: "ctrl").font(.system(size: 26, weight: .semibold))
        case .meta: Text(verbatim: "meta").font(.system(size: 26, weight: .semibold))
        case .shift: Image(systemName: shifted ? "shift.fill" : "shift").font(.system(size: 30, weight: .medium))
        case .enter: Image(systemName: "return").font(.system(size: 30, weight: .medium))
        case .hide: Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 30, weight: .medium))
        case .phone:
            Label("Phone Keyboard", systemImage: "iphone")
                .font(.system(size: 24, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 6)
        case .tab, .backspace, .left, .down, .up, .right:
            Image(systemName: key.barKey?.systemImage ?? "questionmark").font(.system(size: 30, weight: .medium))
        }
    }
}
