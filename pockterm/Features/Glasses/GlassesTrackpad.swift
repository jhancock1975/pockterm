import SwiftUI
import UIKit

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
/// - a tap is a click, a two-finger tap a right-click
/// - touch, hold, then drag holds the button down: selects text, or drags in a
///   program that asks for the mouse
/// - two fingers scroll
///
/// Only fingers count. A mouse's own clicks already reach the pointer through
/// GameController, so the system pointer landing on this view must not click
/// a second time.
final class TrackpadSurface: UIView {
    var pointer: GlassesPointer = .shared

    private var scroll = TrackpadMath.Scroll()
    private var lastMove: CGPoint = .zero
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityIdentifier = "glasses-trackpad"
        accessibilityLabel = String(localized: "Trackpad")
        accessibilityTraits = .allowsDirectInteraction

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
        follow(pan)
    }

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began:
            lastMove = hold.location(in: self)
            haptic.impactOccurred()
            pointer.press(.left)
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
        let velocity = pan.velocity(in: self)
        let gain = TrackpadMath.gain(fingerSpeed: hypot(velocity.x, velocity.y))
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
        click(.left)
    }

    @objc private func rightClicked(_ tap: UITapGestureRecognizer) {
        click(.right)
    }

    func click(_ button: GlassesPointer.Button) {
        haptic.impactOccurred()
        pointer.press(button)
        pointer.release(button)
    }
}

private struct TrackpadSurfaceView: UIViewRepresentable {
    func makeUIView(context: Context) -> TrackpadSurface { TrackpadSurface() }
    func updateUIView(_ uiView: TrackpadSurface, context: Context) {}
}

/// The trackpad as the phone shows it in glasses mode: the pad, a line saying
/// what the gestures do, and labelled click buttons for anyone who'd rather
/// tap a button than learn a gesture.
struct GlassesTrackpadView: View {
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.white.opacity(0.18))
                Text("Drag to move the pointer on the glasses. Tap to click, tap with two fingers to right-click, drag with two fingers to scroll. Touch and hold, then drag, to select.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .allowsHitTesting(false)
                TrackpadSurfaceView()
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            HStack(spacing: 10) {
                clickButton("Click", systemImage: "cursorarrow.click", .left,
                            id: "glasses-trackpad-click")
                clickButton("Right-Click", systemImage: "cursorarrow.click.2", .right,
                            id: "glasses-trackpad-right-click")
            }
            .frame(height: 52)
        }
        .padding(12)
    }

    private func clickButton(_ title: LocalizedStringKey, systemImage: String,
                             _ button: GlassesPointer.Button, id: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            GlassesPointer.shared.press(button)
            GlassesPointer.shared.release(button)
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .accessibilityIdentifier(id)
    }
}
