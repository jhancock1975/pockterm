import SwiftUI
import UIKit
import SwiftTerm

extension Notification.Name {
    /// Posted when Mouse Mode comes up or goes away, so the glasses keyboard
    /// can take focus back.
    static let glassesMouseModeChanged = Notification.Name("pockterm.glassesMouseModeChanged")
}

/// Mouse Mode: the phone's screen while a Bluetooth mouse drives the pointer
/// on the glasses.
///
/// It covers the phone and asks iOS to lock the system pointer. Unlocked, iOS
/// keeps its own pointer on the phone, and that pointer stopping at the
/// phone's top edge is what stopped the mouse on the glasses: the pointer
/// there is bounded by the glasses only. Only the controller in charge of the
/// screen can ask for the lock, and SwiftUI's own can't be told to, hence a
/// UIKit controller presented over everything.
final class MouseModeController: UIHostingController<MouseModeView> {
    /// The keyboard while Mouse Mode is up. iOS won't give focus to the
    /// glasses keyboard behind a presented screen, so this one types into
    /// the same terminal.
    private let keyboard = TerminalKeyboardProxy()

    init(terminal: TerminalView) {
        super.init(rootView: MouseModeView())
        modalPresentationStyle = .overFullScreen
        // Lets Mouse Mode hide the status bar: over it, the phone's pointer
        // reported nothing, which kept the glasses pointer off the top rows.
        modalPresentationCapturesStatusBarAppearance = true
        view.backgroundColor = .black
        keyboard.frame = .zero
        keyboard.isAccessibilityElement = false
        keyboard.target = terminal
        view.addSubview(keyboard)
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
    }

    /// The phone's pointer over Mouse Mode, which covers the whole phone,
    /// placed at the same spot on the glasses. A small margin, so the
    /// glasses' edges are reachable without the pointer having to sit
    /// exactly on the phone's.
    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began || hover.state == .changed else { return }
        let point = hover.location(in: view)
        let fraction = Self.fraction(of: point, in: view.bounds, safeArea: view.safeAreaInsets)
        GlassesMouseInput.shared.phonePoint = point
        GlassesMouseInput.shared.hovered(fractionX: fraction.x, fractionY: fraction.y)
    }

    /// Where `point` sits across the part of the phone the pointer can use:
    /// inside the safe area (the Dynamic Island and the screen's rounded
    /// corners are out of reach), less a small margin so the glasses' edges
    /// don't need the pointer pressed exactly against the phone's. Not clamped.
    static func fraction(of point: CGPoint, in bounds: CGRect, safeArea: UIEdgeInsets) -> CGPoint {
        let margin: CGFloat = 12
        let area = bounds.inset(by: safeArea).insetBy(dx: margin, dy: margin)
        guard area.width > 0, area.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: (point.x - area.minX) / area.width, y: (point.y - area.minY) / area.height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersPointerLocked: Bool { true }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    // Typing still goes to the terminal, through the keyboard proxy behind.
    override var canBecomeFirstResponder: Bool { false }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfPrefersPointerLocked()
        keyboard.requestFocus()
        NotificationCenter.default.post(name: .glassesMouseModeChanged, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Hand the terminal back before the glasses keyboard takes focus again.
        _ = keyboard.resignFirstResponder()
        keyboard.target = nil
        GlassesMouseInput.shared.stopHover()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        NotificationCenter.default.post(name: .glassesMouseModeChanged, object: nil)
    }
}

struct MouseModeView: View {
    @AppStorage(GlassesMouseInput.enabledKey) private var mouseOn = false
    @State private var locked: Bool?
    private let status = GlassesMouseInput.shared.status

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "computermouse")
                .font(.system(size: 56))
                .foregroundStyle(.white.opacity(0.8))
            Text("Mouse on Glasses")
                .font(.title2.bold())
            Text("The mouse moves the pointer on the glasses. Click to click, right-click copies what's selected, the wheel scrolls. The keyboard still types into the terminal.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.7))
            Text(lockLine)
                .font(.callout.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.yellow)
                .accessibilityIdentifier("glasses-mouse-lock-state")
            #if DEBUG
            Text(debugLine)
                .font(.caption.monospaced())
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.6))
            #endif
            Spacer()
            Button {
                mouseOn = false
            } label: {
                Label("Use Trackpad", systemImage: "hand.point.up.left")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("glasses-use-trackpad")
        }
        .padding(28)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onReceive(NotificationCenter.default.publisher(for: UIPointerLockState.didChangeNotification)) { _ in
            readLock()
        }
        .onReceive(NotificationCenter.default.publisher(for: .glassesMouseModeChanged)) { _ in
            readLock()
        }
    }

    private var lockLine: String {
        if !status.connected { return String(localized: "No mouse is connected.") }
        if status.followsPhone {
            return String(localized: "Following the phone's pointer: anywhere on the phone is the same place on the glasses.")
        }
        switch locked {
        case true?: return String(localized: "The phone's pointer is locked: the mouse stays on the glasses.")
        case false?: return String(localized: "iOS didn't lock the phone's pointer, so the mouse may still stop at the phone's edges.")
        case nil: return String(localized: "iOS reports no pointer lock on this phone.")
        }
    }

    #if DEBUG
    /// Development builds only: what the phone is actually delivering, so a
    /// screenshot says whether hover arrives on this phone.
    private var debugLine: String {
        let pointer = GlassesPointer.shared
        let at = pointer.location.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-"
        let size = pointer.target.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" } ?? "-"
        let phone = GlassesMouseInput.shared.phonePoint.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-"
        return "hover \(status.hovers) · moves \(status.moves)\nphone \(phone) · glasses \(at) of \(size)"
    }
    #endif

    private func readLock() {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication }
        locked = scene?.pointerLockState?.isLocked
    }
}

/// Puts Mouse Mode up over the phone while `isOn`, and takes it down after.
struct MouseModePresenter: UIViewControllerRepresentable {
    let isOn: Bool
    let terminal: TerminalView

    final class Coordinator { var shown: MouseModeController? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        let coordinator = context.coordinator
        // On the next turn: presenting from inside SwiftUI's update is refused.
        DispatchQueue.main.async {
            // From the window's topmost controller: this one is a zero-size
            // background view's, which isn't in the presentation chain.
            if isOn, coordinator.shown == nil, var top = host.view.window?.rootViewController {
                while let next = top.presentedViewController { top = next }
                let mode = MouseModeController(terminal: terminal)
                coordinator.shown = mode
                top.present(mode, animated: true)
            } else if !isOn, let shown = coordinator.shown {
                coordinator.shown = nil
                shown.dismiss(animated: true)
            }
        }
    }

    static func dismantleUIViewController(_ host: UIViewController, coordinator: Coordinator) {
        coordinator.shown?.dismiss(animated: false)
        coordinator.shown = nil
    }
}

/// On the trackpad, while a mouse is connected but switched off: says why,
/// and how to switch.
struct MouseOffBanner: View {
    @AppStorage(GlassesMouseInput.enabledKey) private var mouseOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("A Bluetooth mouse is connected", systemImage: "computermouse")
                .font(.subheadline.bold())
            Text("It's off while the phone is the trackpad, so there is one pointer on the glasses. Use Mouse switches to the mouse; Use Trackpad on the next screen switches back.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                mouseOn = true
            } label: {
                Label("Use Mouse", systemImage: "computermouse.fill")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .accessibilityIdentifier("glasses-use-mouse")
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
    }
}
