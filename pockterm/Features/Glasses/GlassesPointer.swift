import UIKit
import GameController
import Observation
import SwiftTerm

/// A mouse pointer on the glasses.
///
/// iOS keeps the system pointer on the phone: an iPhone's external display
/// takes no input. So a connected mouse is read raw through GameController,
/// and this draws a pointer of its own over the terminal on the glasses and
/// acts on the clicks there.
///
/// When the program in the terminal asks for the mouse (tmux with `mouse on`,
/// vim, htop), clicks, drags and the wheel go to it as terminal mouse events.
/// Otherwise a drag selects text, a double-click selects a word and a
/// triple-click a line, a right-click copies the selection, and the wheel
/// scrolls back through the history.
@MainActor
final class GlassesPointer {
    static let shared = GlassesPointer()

    enum Button: Int { case left = 0, middle = 1, right = 2 }

    /// The terminal on the glasses. Nil when the glasses show no terminal;
    /// the mouse then does nothing.
    var target: TerminalView? {
        didSet {
            guard target !== oldValue else { return }
            pressed = nil
            onKeyboard = false
            anchor = nil
            location = nil
            hide()
        }
    }

    /// A control drawn on the glasses (the Keyboard button), in window
    /// coordinates. A left click on it runs `onHotspot` instead of reaching
    /// the terminal, so it can't leak a click into mouse reporting.
    var hotspot: CGRect?
    var onHotspot: (() -> Void)?
    /// A second one: the glasses' Screen Keyboard button.
    var secondaryHotspot: CGRect?
    var onSecondaryHotspot: (() -> Void)?

    /// The keyboard drawn on the glasses, when it's up.
    var keyboard: GlassesScreenKeyboard = .shared
    /// A left button went down on a key of it, and its release is still to come.
    private var onKeyboard = false

    /// Whether `location` is over `spot`.
    private func over(_ spot: CGRect?) -> Bool {
        guard let target, let location, let spot, target.window != nil else { return false }
        let rect = target.convert(spot, from: nil)
            .offsetBy(dx: -target.contentOffset.x, dy: -target.contentOffset.y)
        return rect.contains(location)
    }

    /// The area the pointer moves in, in the terminal's visible-area
    /// coordinates: the terminal, and below it the keyboard while that's up
    /// (the terminal shrinks to make room, and the keys are clicked with
    /// this same pointer).
    private var extent: CGSize {
        guard let target else { return .zero }
        if keyboard.isUp, let window = target.window { return window.bounds.size }
        return target.bounds.size
    }

    /// Where `location` is across the keyboard (0...1 each way), if it's over it.
    private var keyboardPoint: CGPoint? {
        guard keyboard.isUp, let target, let location, let window = target.window else { return nil }
        let at = target.convert(CGPoint(x: location.x, y: location.y + target.contentOffset.y), to: window)
        let size = window.bounds.size
        let top = size.height * (1 - GlassesKeyboardLayout.heightFraction)
        guard size.width > 0, at.y >= top else { return nil }
        return CGPoint(x: at.x / size.width, y: (at.y - top) / (size.height - top))
    }

    /// Points the pointer moves per unit of mouse movement.
    var speed: CGFloat = 1.5

    /// Where the pointer is, in the terminal's visible area (0,0 at its top
    /// left, unaffected by scrolling). Starts in the middle.
    private(set) var location: CGPoint?
    private(set) var isShown = false

    private var pressed: Button?
    /// Buffer position a selection drag started at.
    private var anchor: Position?
    /// Last cell a motion event was reported for, so a slow drag inside one
    /// cell doesn't flood the program.
    private var lastCell: Position?
    private var hideWork: DispatchWorkItem?
    /// The last left click, for telling a double or triple click apart.
    private var lastClick: (time: TimeInterval, cell: Position, count: Int)?
    /// The longest gap between the clicks of a double or triple click.
    static let multiClickInterval: TimeInterval = 0.45
    /// Clock for multi-click timing; tests replace it.
    var now: () -> TimeInterval = { CACurrentMediaTime() }
    private lazy var arrow: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        let view = UIImageView(image: UIImage(systemName: "cursorarrow", withConfiguration: config))
        view.tintColor = .white
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.9
        view.layer.shadowRadius = 2
        view.layer.shadowOffset = .zero
        view.sizeToFit()
        view.isUserInteractionEnabled = false
        view.accessibilityIdentifier = "glasses-pointer"
        return view
    }()

    // MARK: Input

    /// `scaled` applies `speed`, which suits raw mouse counts; the trackpad
    /// does its own scaling and passes false.
    func move(dx: CGFloat, dy: CGFloat, scaled: Bool = true) {
        guard onGlasses, let target, let start = placed() else { return }
        let size = extent
        let factor = scaled ? speed : 1
        location = CGPoint(x: min(max(start.x + dx * factor, 0), size.width - 1),
                           y: min(max(start.y + dy * factor, 0), size.height - 1))
        show()
        drag()
    }

    /// Puts the pointer at the same fraction of the glasses terminal (0...1
    /// each way) as the phone's own pointer is across Mouse Mode: an absolute
    /// mapping, so the phone's edges can't stop it short of the glasses' edges.
    func place(fractionX: CGFloat, fractionY: CGFloat) {
        guard onGlasses, target != nil else { return }
        let size = extent
        guard size.width > 0, size.height > 0 else { return }
        func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
        location = CGPoint(x: min(clamp(fractionX) * size.width, size.width - 1),
                           y: min(clamp(fractionY) * size.height, size.height - 1))
        show()
        drag()
    }

    /// `startsDrag` is a press that begins a drag (the trackpad's tap, then
    /// drag): it starts a fresh selection rather than counting as the next
    /// click of a double or triple click.
    /// Whether a button is held, so the same click arriving twice (as a
    /// mouse button and as a touch from the phone's pointer) presses once.
    var isPressed: Bool { pressed != nil || onKeyboard }

    func press(_ button: Button, startsDrag: Bool = false) {
        guard onGlasses else { return }
        _ = placed()
        guard let target, let cell = screenCell() else { return }
        show()
        // The keyboard on the glasses takes the click: a key, never the terminal.
        if let point = keyboardPoint {
            if button == .left {
                onKeyboard = true
                keyboard.pointerDown(x: point.x, y: point.y)
            }
            return
        }
        if button == .left, over(hotspot) {
            onHotspot?()
            return
        }
        if button == .left, over(secondaryHotspot) {
            onSecondaryHotspot?()
            return
        }
        pressed = button
        lastCell = cell
        let terminal = target.getTerminal()
        if terminal.mouseMode != .off {
            let flags = terminal.encodeButton(button: button.rawValue, release: false,
                                              shift: false, meta: false, control: false)
            terminal.sendEvent(buttonFlags: flags, x: cell.col, y: cell.row)
            return
        }
        switch button {
        case .left:
            let count = startsDrag ? 1 : clickCount(at: cell)
            lastClick = startsDrag ? nil : (now(), cell, count)
            anchor = nil
            guard let at = bufferCell() else { return }
            switch count {
            case 1:
                target.clearSelection()
                anchor = at
            case 2:
                target.selection.selectWordOrExpression(at: at, in: terminal.buffer)
            default:
                target.selection.select(row: at.row)
            }
        case .right:
            if let text = target.getSelection(), !text.isEmpty {
                UIPasteboard.general.string = text
                target.clearSelection()
            }
        case .middle:
            break
        }
    }

    func release(_ button: Button) {
        if button == .left, onKeyboard {
            onKeyboard = false
            keyboard.pointerUp()
            return
        }
        guard let target, pressed == button else { return }
        pressed = nil
        anchor = nil
        let terminal = target.getTerminal()
        // X10 mode reports presses only.
        guard terminal.mouseMode != .off, terminal.mouseMode != .x10,
              let cell = screenCell() else { return }
        let flags = terminal.encodeButton(button: button.rawValue, release: true,
                                          shift: false, meta: false, control: false)
        terminal.sendEvent(buttonFlags: flags, x: cell.col, y: cell.row)
    }

    /// 1, 2 or 3: how many clicks in a row this one makes, in about the same
    /// place.
    private func clickCount(at cell: Position) -> Int {
        guard let last = lastClick, now() - last.time <= Self.multiClickInterval,
              last.cell.row == cell.row, abs(last.cell.col - cell.col) <= 1 else { return 1 }
        return min(last.count + 1, 3)
    }

    /// `lines` up is positive, as a wheel turned away from you.
    func scroll(lines: Int) {
        guard onGlasses else { return }
        _ = placed()
        guard let target, lines != 0 else { return }
        show()
        let terminal = target.getTerminal()
        if terminal.mouseMode != .off, let cell = screenCell() {
            let flags = terminal.encodeButton(button: lines > 0 ? 4 : 5, release: false,
                                              shift: false, meta: false, control: false)
            for _ in 0..<abs(lines) {
                terminal.sendEvent(buttonFlags: flags, x: cell.col, y: cell.row)
            }
        } else if lines > 0 {
            target.scrollUp(lines: lines)
        } else {
            target.scrollDown(lines: -lines)
        }
    }

    /// False while the terminal is on the phone. When the app comes back from
    /// the background before the glasses do, iOS mirrors the phone onto them
    /// and the terminal sits on the phone under its top bar: a pointer drawn
    /// there was stuck below the top of the picture. A terminal in no window
    /// at all (as in tests) still counts.
    var onGlasses: Bool {
        guard let window = target?.window else { return target != nil }
        let onGlasses = window.windowScene?.session.role == .windowExternalDisplayNonInteractive
        if !onGlasses { hide() }
        return onGlasses
    }

    /// The pointer's location, putting it in the middle of the terminal if
    /// the mouse hasn't moved yet: a click straight away lands somewhere.
    private func placed() -> CGPoint? {
        if let location { return location }
        guard let size = target?.bounds.size, size.width > 0, size.height > 0 else { return nil }
        location = CGPoint(x: size.width / 2, y: size.height / 2)
        return location
    }

    private func drag() {
        guard keyboardPoint == nil, let target, let cell = screenCell() else { return }
        let terminal = target.getTerminal()
        switch terminal.mouseMode {
        case .off:
            if pressed == .left, let anchor, let end = bufferCell() {
                target.setSelectionRange(start: anchor, end: end)
            }
        case .buttonEventTracking, .anyEvent:
            guard cell != lastCell else { return }
            if pressed == nil && terminal.mouseMode != .anyEvent { return }
            lastCell = cell
            // 3 is "no button": plain motion, which only any-event mode reports.
            let button = pressed?.rawValue ?? 3
            terminal.sendMotion(buttonFlags: button, x: cell.col, y: cell.row,
                                pixelX: Int(location?.x ?? 0), pixelY: Int(location?.y ?? 0))
        default:
            break
        }
    }

    // MARK: Cells

    /// The cell size SwiftTerm lays the terminal out with: the width of "W"
    /// and the font's line height.
    private func cellSize(_ view: TerminalView) -> CGSize {
        let font = view.font
        let width = ("W" as NSString).size(withAttributes: [.font: font]).width
        let height = ceil(font.ascender - font.descender + font.leading)
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    /// The screen cell under the pointer: what mouse reporting uses.
    func screenCell() -> Position? {
        guard let target, let location else { return nil }
        let cell = cellSize(target)
        let terminal = target.getTerminal()
        return Position(col: min(Int(location.x / cell.width), terminal.cols - 1),
                        row: min(Int(location.y / cell.height), terminal.rows - 1))
    }

    /// The buffer cell under the pointer, counting scrollback: what selection
    /// uses.
    private func bufferCell() -> Position? {
        guard let target, let location else { return nil }
        let cell = cellSize(target)
        let terminal = target.getTerminal()
        let row = Int((target.contentOffset.y + location.y) / cell.height)
        return Position(col: min(Int(location.x / cell.width), terminal.cols - 1), row: max(row, 0))
    }

    // MARK: Drawing

    private func show() {
        // In the window, above the keyboard too; a terminal in no window keeps it beside it.
        guard let target, let host = target.window ?? target.superview, let location else { return }
        if arrow.superview !== host { host.addSubview(arrow) }
        host.bringSubviewToFront(arrow)
        let tip = target.convert(CGPoint(x: location.x, y: location.y + target.contentOffset.y), to: host)
        // The arrow's tip is its top-left corner, give or take the shadow.
        arrow.frame.origin = CGPoint(x: tip.x - 3, y: tip.y - 2)
        arrow.isHidden = false
        isShown = true
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private func hide() {
        hideWork?.cancel()
        hideWork = nil
        arrow.isHidden = true
        isShown = false
    }
}

/// Feeds every connected mouse into `GlassesPointer`, when the Bluetooth
/// mouse is switched on for the glasses. It's off by default: with the glasses
/// connected the phone is the trackpad, and a mouse would put a second pointer
/// on the phone that stops at the phone's edges.
@MainActor
final class GlassesMouseInput {
    static let shared = GlassesMouseInput()

    /// The setting: whether a Bluetooth mouse drives the pointer on the glasses.
    static let enabledKey = "glassesBluetoothMouse"
    /// Read live, so turning it off stops the mouse at once.
    var isEnabled: () -> Bool = { UserDefaults.standard.bool(forKey: GlassesMouseInput.enabledKey) }
    var pointer: GlassesPointer = .shared
    let status = MouseStatus()
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Re-wiring every mouse is harmless (the handlers are just replaced),
        // and it keeps the notification's object out of the main actor.
        observers.append(center.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.shared.refresh() }
        })
        observers.append(center.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.shared.refresh() }
        })
        refresh()
    }

    private func refresh() {
        GCMouse.mice().forEach(attach)
        // UI tests have no mouse to plug in (`-fakeMouseConnected YES`).
        status.connected = !GCMouse.mice().isEmpty
            || UserDefaults.standard.bool(forKey: "fakeMouseConnected")
    }

    private func attach(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }
        mouse.handlerQueue = .main
        // GameController's y axis points up; the screen's points down.
        input.mouseMovedHandler = { _, dx, dy in
            MainActor.assumeIsolated { Self.shared.moved(dx: dx, dy: dy) }
        }
        func wire(_ button: GCControllerButtonInput?, _ which: GlassesPointer.Button) {
            button?.pressedChangedHandler = { _, _, isPressed in
                MainActor.assumeIsolated { Self.shared.button(which, isPressed: isPressed) }
            }
        }
        wire(input.leftButton, .left)
        wire(input.rightButton, .right)
        wire(input.middleButton, .middle)
        input.scroll.yAxis.valueChangedHandler = { _, value in
            MainActor.assumeIsolated { Self.shared.scrolled(value) }
        }
    }

    func moved(dx: Float, dy: Float) {
        guard isEnabled() else { return }
        // While the phone's pointer is driving it, the same mouse's raw
        // movement would move it twice.
        status.moves += 1
        if let hover = lastHover, now() - hover < Self.hoverHold { return }
        pointer.move(dx: CGFloat(dx), dy: CGFloat(-dy))
    }

    /// Mouse Mode's view of where the phone's own pointer is, as a fraction
    /// of the phone's screen. iOS on iPhone keeps its pointer on the phone
    /// even when asked to lock it, and raw mouse movement stops when that
    /// pointer meets the phone's edge. Following the phone's pointer instead
    /// means every point on the phone is a point on the glasses.
    func hovered(fractionX: CGFloat, fractionY: CGFloat) {
        guard isEnabled() else { return }
        lastHover = now()
        status.hovers += 1
        status.followsPhone = true
        pointer.place(fractionX: fractionX, fractionY: fractionY)
    }

    /// A click from the phone's pointer, which iOS delivers as a touch on
    /// the phone (and often not as a mouse button at all): pressed, dragged
    /// and released at the touch's place on the glasses.
    func touchClick(_ phase: UITouch.Phase, fractionX: CGFloat, fractionY: CGFloat) {
        switch phase {
        case .began:
            guard isEnabled() else { return }
            lastHover = now()
            pointer.place(fractionX: fractionX, fractionY: fractionY)
            guard !pointer.isPressed else { return }
            status.clicks += 1
            pointer.press(.left)
        case .moved:
            guard isEnabled() else { return }
            lastHover = now()
            pointer.place(fractionX: fractionX, fractionY: fractionY)
        default:
            pointer.release(.left)
        }
    }

    /// Mouse Mode going away: raw movement drives the pointer again.
    func stopHover() {
        lastHover = nil
        status.followsPhone = false
    }

    /// How long after the last hover raw movement stays ignored.
    static let hoverHold: TimeInterval = 0.5
    /// When a mouse button last went down: Mouse Mode uses it to tell the
    /// phone's pointer clicking (which iOS also turns into a touch on the
    /// phone) from a finger.
    private(set) var lastPress: TimeInterval?
    /// The phone's pointer, in Mouse Mode's points, for its debug line.
    var phonePoint: CGPoint?
    private var lastHover: TimeInterval?
    var now: () -> TimeInterval = { CACurrentMediaTime() }

    func button(_ which: GlassesPointer.Button, isPressed: Bool) {
        // A release always goes through, so turning the mouse off mid-drag
        // doesn't leave a button held.
        if isPressed {
            guard isEnabled() else { return }
            lastPress = now()
            guard !pointer.isPressed else { return }
            pointer.press(which)
        } else {
            pointer.release(which)
        }
    }

    func scrolled(_ value: Float) {
        guard isEnabled() else { return }
        pointer.scroll(lines: Int(value.rounded()))
    }
}

/// Whether a mouse is connected, for the phone's screens to watch.
@MainActor @Observable
final class MouseStatus {
    var connected = false
    /// Whether Mouse Mode is following the phone's pointer (hover events
    /// arrive) rather than raw mouse movement.
    var followsPhone = false
    /// Counts for Mouse Mode's debug line: how many hover events and raw
    /// mouse movements have arrived.
    var hovers = 0
    var moves = 0
    var clicks = 0
}
