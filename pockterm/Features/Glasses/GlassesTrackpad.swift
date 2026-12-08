import SwiftUI
import UIKit
import SwiftTerm

/// The arithmetic behind the trackpad, kept apart from the gestures so it can
/// be tested.
enum TrackpadMath {
    /// How far the pointer moves per point the finger moves. Slow strokes are
    /// close to one-to-one for aiming at a cell; fast ones are multiplied so a
    /// flick crosses the glasses, which are several times wider than the phone.
    static func gain(fingerSpeed: CGFloat) -> CGFloat {
        let slow: CGFloat = 1.2, fast: CGFloat = 4
        let t = min(max(fingerSpeed / 1500, 0), 1)
        return slow + (fast - slow) * t
    }

    /// Turns two-finger movement into whole lines, keeping the remainder so a
    /// slow scroll still gets there. Natural scrolling: fingers moving down
    /// pull the history down into view, which is scrolling up (positive).
    struct Scroll {
        var pointsPerLine: CGFloat = 14
        private var carried: CGFloat = 0

        init(pointsPerLine: CGFloat = 14) { self.pointsPerLine = pointsPerLine }

        mutating func lines(forFingerMove dy: CGFloat) -> Int {
            carried += dy
            let whole = (carried / pointsPerLine).rounded(.towardZero)
            carried -= whole * pointsPerLine
            return Int(whole)
        }

        mutating func reset() { carried = 0 }
    }
}

/// The phone's screen as a trackpad for the pointer on the glasses (#65).
///
/// - one finger drags the pointer
/// - a tap is a click; double-tap selects a word, triple-tap a line
/// - tap, then touch again and drag, holds the button down: selects text, or
///   drags in a program that asks for the mouse. So does touch, hold, drag.
/// - a two-finger tap opens Copy / Paste / Select All, with Right-Click in
///   Program when the program uses the mouse
/// - two fingers scroll
///
/// Only fingers count. A mouse's own clicks already reach the pointer through
/// GameController, so the system pointer landing on this view must not click
/// a second time.
final class TrackpadSurface: UIView, UIEditMenuInteractionDelegate {
    var pointer: GlassesPointer = .shared

    /// How soon after a tap a new touch has to start for its drag to hold the
    /// button down.
    /// UI tests widen it (`-trackpadTapDragWindow 3`): XCUITest can't put a
    /// tap and a drag half a second apart.
    static let tapThenDragWindow: TimeInterval = {
        let override = UserDefaults.standard.double(forKey: "trackpadTapDragWindow")
        return override > 0 ? override : 0.5
    }()

    private var scroll = TrackpadMath.Scroll()
    private var lastMove: CGPoint = .zero
    private var lastTapAt: TimeInterval = -.infinity
    private var dragging = false
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityIdentifier = "glasses-trackpad"
        accessibilityLabel = String(localized: "Trackpad")
        accessibilityTraits = .allowsDirectInteraction
        addInteraction(menu)

        let fingers = [NSNumber(value: UITouch.TouchType.direct.rawValue)]

        let move = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1

        let twoFingers = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        twoFingers.minimumNumberOfTouches = 2
        twoFingers.maximumNumberOfTouches = 2

        let click = UITapGestureRecognizer(target: self, action: #selector(clicked(_:)))
        let rightClick = UITapGestureRecognizer(target: self, action: #selector(rightClicked(_:)))
        rightClick.numberOfTouchesRequired = 2

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.35

        for recognizer in [move, twoFingers, click, rightClick, hold] as [UIGestureRecognizer] {
            recognizer.allowedTouchTypes = fingers
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func moved(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            // A touch that starts just after a tap is the second half of
            // tap-then-drag: the button goes down for the length of the drag.
            if CACurrentMediaTime() - lastTapAt <= Self.tapThenDragWindow {
                dragging = true
                haptic.impactOccurred()
                pointer.press(.left, startsDrag: true)
            }
            follow(pan)
        case .changed:
            follow(pan)
        default:
            if dragging {
                dragging = false
                pointer.release(.left)
            }
        }
    }

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began:
            lastMove = hold.location(in: self)
            haptic.impactOccurred()
            pointer.press(.left, startsDrag: true)
        case .changed:
            let here = hold.location(in: self)
            let dx = here.x - lastMove.x, dy = here.y - lastMove.y
            lastMove = here
            // The long press has no velocity of its own; a held drag is for
            // aiming, so it stays at the slow gain.
            let gain = TrackpadMath.gain(fingerSpeed: 0)
            pointer.move(dx: dx * gain, dy: dy * gain, scaled: false)
        case .ended, .cancelled, .failed:
            pointer.release(.left)
        default:
            break
        }
    }

    private func follow(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        // Selecting is aiming: keep a drag that holds the button at the slow
        // gain, whatever the speed.
        let velocity = pan.velocity(in: self)
        let gain = TrackpadMath.gain(fingerSpeed: dragging ? 0 : hypot(velocity.x, velocity.y))
        pointer.move(dx: delta.x * gain, dy: delta.y * gain, scaled: false)
    }

    @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { scroll.reset() }
        let dy = pan.translation(in: self).y
        pan.setTranslation(.zero, in: self)
        let lines = scroll.lines(forFingerMove: dy)
        if lines != 0 { pointer.scroll(lines: lines) }
    }

    @objc private func clicked(_ tap: UITapGestureRecognizer) {
        lastTapAt = CACurrentMediaTime()
        click()
    }

    @objc private func rightClicked(_ tap: UITapGestureRecognizer) {
        showMenu(at: tap.location(in: self))
    }

    func click() {
        haptic.impactOccurred()
        pointer.press(.left)
        pointer.release(.left)
    }

    // MARK: Menu

    /// Opens Copy / Paste / Select All, pointing at `point` on the pad.
    func showMenu(at point: CGPoint) {
        haptic.impactOccurred()
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    /// Whether the program in the terminal takes mouse clicks.
    var programUsesMouse: Bool {
        guard let target = pointer.target else { return false }
        return target.getTerminal().mouseMode != .off
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard programUsesMouse else { return UIMenu(children: suggestedActions) }
        let rightClick = UIAction(title: String(localized: "Right-Click in Program"),
                                  image: UIImage(systemName: "cursorarrow.click.2")) { [weak self] _ in
            guard let pointer = self?.pointer else { return }
            pointer.press(.right)
            pointer.release(.right)
        }
        return UIMenu(children: suggestedActions + [rightClick])
    }

    // The menu's Copy, Paste and Select All come from the responder chain, so
    // Paste is the system's own and asks no permission.
    override var canBecomeFirstResponder: Bool { false }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)):
            return !(pointer.target?.getSelection() ?? "").isEmpty
        case #selector(paste(_:)):
            return pointer.target != nil && UIPasteboard.general.hasStrings
        case #selector(selectAll(_:)):
            return pointer.target != nil
        default:
            return false
        }
    }

    override func copy(_ sender: Any?) {
        guard let text = pointer.target?.getSelection(), !text.isEmpty else { return }
        UIPasteboard.general.string = text
    }

    override func paste(_ sender: Any?) {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        pointer.target?.paste(text: text)
    }

    override func selectAll(_ sender: Any?) {
        pointer.target?.selectAll()
    }
}

private struct TrackpadSurfaceView: UIViewRepresentable {
    let pad: TrackpadPad
    func makeUIView(context: Context) -> TrackpadSurface {
        let surface = TrackpadSurface()
        pad.surface = surface
        return surface
    }
    func updateUIView(_ uiView: TrackpadSurface, context: Context) { pad.surface = uiView }
}

/// Lets the buttons under the pad reach the pad itself.
@MainActor
private final class TrackpadPad {
    weak var surface: TrackpadSurface?
}

/// The trackpad as the phone shows it in glasses mode: the pad, a line saying
/// what the gestures do, and labelled buttons for anyone who'd rather tap a
/// button than learn a gesture.
struct GlassesTrackpadView: View {
    @State private var pad = TrackpadPad()

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.white.opacity(0.18))
                Text("Drag to move the pointer on the glasses. Tap to click, double-tap to select a word, triple-tap for a line. Tap, then drag, to select. Two fingers: tap for Copy and Paste, drag to scroll.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .allowsHitTesting(false)
                TrackpadSurfaceView(pad: pad)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            HStack(spacing: 10) {
                button("Click", systemImage: "cursorarrow.click", id: "glasses-trackpad-click") {
                    pad.surface?.click()
                }
                button("Right-Click", systemImage: "cursorarrow.click.2",
                       id: "glasses-trackpad-right-click") {
                    guard let surface = pad.surface else { return }
                    surface.showMenu(at: CGPoint(x: surface.bounds.midX, y: surface.bounds.maxY - 8))
                }
            }
            .frame(height: 52)
        }
        .padding(12)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .accessibilityIdentifier(id)
    }
}
