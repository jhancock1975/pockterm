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

    /// Takes every touch on the phone, so a mouse click (which iOS also
    /// turns into a touch where the phone's pointer is) reaches only the
    /// glasses; a finger's tap on Use Trackpad is passed on.
    private let shield = ClickShield()
    private let trackpadButton: ButtonFrame
    private let keyboardButton: ButtonFrame
    private let state: MouseModeState

    init(terminal: TerminalView) {
        let trackpadButton = ButtonFrame()
        let keyboardButton = ButtonFrame()
        let state = MouseModeState()
        self.trackpadButton = trackpadButton
        self.keyboardButton = keyboardButton
        self.state = state
        super.init(rootView: MouseModeView(trackpadButton: trackpadButton,
                                           keyboardButton: keyboardButton, state: state))
        modalPresentationStyle = .overFullScreen
        // Lets Mouse Mode hide the status bar: over it, the phone's pointer
        // reported nothing, which kept the glasses pointer off the top rows.
        modalPresentationCapturesStatusBarAppearance = true
        view.backgroundColor = .black
        keyboard.frame = .zero
        keyboard.isAccessibilityElement = false
        keyboard.target = terminal
        keyboard.showsKeyBar = false
        // iPad draws a shortcuts bar (undo, redo, paste) even over an empty
        // keyboard, in the keyboard window above the click shield: a grey
        // strip along the bottom where clicks never reached the glasses.
        keyboard.inputAssistantItem.leadingBarButtonGroups = []
        keyboard.inputAssistantItem.trailingBarButtonGroups = []
        view.addSubview(keyboard)
        NotificationCenter.default.addObserver(forName: .glassesShowPhoneKeyboard, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showPhoneKeyboard() }
        }
        NotificationCenter.default.addObserver(forName: .glassesHidePhoneKeyboard, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hidePhoneKeyboard() }
        }
        NotificationCenter.default.addObserver(forName: .glassesToggleKeyboard, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggleKeyboard() }
        }
        // Mouse Mode starts without the keyboard. Show Keyboard brings it up
        // with the key bar, and the key bar's Hide Keyboard takes it away;
        // the proxy then goes back to holding the keyboard silently, so a
        // hardware keyboard still types.
        keyboard.onFocusChange = { [weak self] up in
            guard let self else { return }
            self.state.keyboardUp = up && self.keyboard.showsKeyBar
            if !up, self.keyboard.showsKeyBar, !self.closing {
                self.keyboard.showsKeyBar = false
                DispatchQueue.main.async { [weak self] in self?.keyboard.requestFocus() }
            }
        }
        shield.onTap = { [weak self] point in
            guard let self else { return }
            if let frame = self.keyboardButton.frame, frame.contains(point) {
                self.toggleKeyboard()
            } else if let frame = self.trackpadButton.frame, frame.contains(point) {
                UserDefaults.standard.set(false, forKey: GlassesMouseInput.enabledKey)
            }
        }
        #if DEBUG
        // UI tests (`-fakeMousePointer YES`): the sim has no Bluetooth mouse,
        // so a tap off Use Trackpad plays the part of the phone's pointer
        // clicking: it hovers there first, as the real one does.
        if UserDefaults.standard.bool(forKey: "fakeMousePointer") {
            shield.beforeTouch = { [weak self] point in
                guard let self else { return }
                let inWindow = self.view.convert(point, to: nil)
                // With the glasses' keyboard up, every part of the phone is a
                // place on the glasses (a mouse click is never a tap on these).
                if !GlassesScreenKeyboard.shared.isUp {
                    if self.trackpadButton.frame?.contains(inWindow) == true { return }
                    if self.keyboardButton.frame?.contains(inWindow) == true { return }
                }
                self.pointerHovered(at: point)
            }
        }
        #endif
        shield.onClick = { [weak self] phase, point in
            guard let self else { return }
            let fraction = Self.fraction(of: point, in: self.view.bounds, safeArea: self.view.safeAreaInsets)
            GlassesMouseInput.shared.touchClick(phase, fractionX: fraction.x, fractionY: fraction.y)
        }
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
    }

    private var closing = false

    /// The soft keyboard and key bar sit in iOS's keyboard window, above the
    /// click shield, so while they're up they take the pointer's clicks over
    /// the bottom of the phone (the bottom of the glasses). That is why they
    /// are a choice made with a button and not always on.
    private func toggleKeyboard() {
        // With no hardware keyboard the phone's keyboard is no use here: it
        // covers the part of the phone the mouse clicks on, and wearing the
        // glasses means not looking at the phone anyway. The keyboard is
        // drawn on the glasses, and clicked with the pointer.
        // Unless the user chose the phone's (the key bar, or the glasses' Phone
        // Keyboard key): touch typists. Either one up, the button puts it away.
        if !GlassesScreenKeyboard.hardwareKeyboardAttached {
            let glasses = GlassesScreenKeyboard.shared
            if glasses.isUp {
                glasses.isUp = false
                return
            }
            if !keyboard.showsKeyBar, GlassesKeyboardChoice.preferred(inMouseMode: true) == .glasses {
                glasses.isUp = true
                return
            }
        }
        if keyboard.showsKeyBar {
            // Let go entirely, the way the key bar's Hide Keyboard does: on
            // iPad, swapping the keyboard for an empty one left a grey shell.
            // onFocusChange takes the proxy's silent hold back.
            _ = keyboard.resignFirstResponder()
            state.keyboardUp = false
        } else {
            keyboard.showsKeyBar = true
            if !keyboard.isFirstResponder { keyboard.requestFocus() }
            state.keyboardUp = true
        }
    }

    private func showPhoneKeyboard() {
        keyboard.showsKeyBar = true
        if !keyboard.isFirstResponder { keyboard.requestFocus() }
        state.keyboardUp = true
    }

    private func hidePhoneKeyboard() {
        guard keyboard.showsKeyBar else { return }
        _ = keyboard.resignFirstResponder()
        state.keyboardUp = false
    }

    /// The phone's pointer over Mouse Mode, which covers the whole phone,
    /// placed at the same spot on the glasses. A small margin, so the
    /// glasses' edges are reachable without the pointer having to sit
    /// exactly on the phone's.
    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began || hover.state == .changed else { return }
        pointerHovered(at: hover.location(in: view))
    }

    private func pointerHovered(at point: CGPoint) {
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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if shield.superview == nil { view.addSubview(shield) }
        view.bringSubviewToFront(shield)
        shield.frame = view.bounds
        updateDebugMap()
    }

    /// Development builds: where the glasses' keys are on the phone (UI tests
    /// can't see the glasses), as fractions of the phone's screen.
    private func updateDebugMap() {
        #if DEBUG
        let bounds = view.bounds, safe = view.safeAreaInsets
        guard bounds.width > 0 else { return }
        let map = GlassesScreenKeyboard.debugMap { glasses in
            let area = bounds.inset(by: safe).insetBy(dx: 12, dy: 12)
            return CGPoint(x: (area.minX + glasses.x * area.width) / bounds.width,
                           y: (area.minY + glasses.y * area.height) / bounds.height)
        }
        if state.keyMap != map { state.keyMap = map }
        #endif
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        GlassesScreenKeyboard.shared.mouseModeUp = true
        setNeedsUpdateOfPrefersPointerLocked()
        keyboard.requestFocus()
        NotificationCenter.default.post(name: .glassesMouseModeChanged, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Hand the terminal back before the glasses keyboard takes focus again.
        closing = true
        GlassesScreenKeyboard.shared.mouseModeUp = false
        _ = keyboard.resignFirstResponder()
        keyboard.target = nil
        GlassesMouseInput.shared.stopHover()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        NotificationCenter.default.post(name: .glassesMouseModeChanged, object: nil)
    }
}

/// Where Use Trackpad is on screen, for the shield to pass a finger's tap on.
final class ButtonFrame { var frame: CGRect? }

/// Mouse Mode's cover: every touch on the phone lands here. iOS turns a
/// Bluetooth mouse's click into a touch where the phone's pointer is, so a
/// touch from the mouse is the click, and goes to the glasses (press, drag,
/// release). A finger's tap is passed on, for Use Trackpad.
final class ClickShield: UIView {
    var onTap: (CGPoint) -> Void = { _ in }
    var onClick: (UITouch.Phase, CGPoint) -> Void = { _, _ in }
    /// UI tests only: called with a touch's place before it is judged.
    var beforeTouch: (CGPoint) -> Void = { _ in }
    var lastHoverPoint: () -> CGPoint? = { GlassesMouseInput.shared.phonePoint }
    var lastMousePress: () -> TimeInterval? = { GlassesMouseInput.shared.lastPress }
    var now: () -> TimeInterval = { CACurrentMediaTime() }
    private var fromMouse = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Whether a touch came from the mouse: iOS says it's a pointer's, a
    /// mouse button has just gone down, or it landed where the phone's
    /// pointer last hovered (it hovers there before clicking; a finger
    /// doesn't hover at all).
    static func isMouseTouch(at point: CGPoint, lastHover: CGPoint?, pointerTouch: Bool,
                             began: TimeInterval, lastPress: TimeInterval?) -> Bool {
        if pointerTouch { return true }
        if let lastPress, lastPress >= began - 0.3 { return true }
        guard let lastHover else { return false }
        return hypot(point.x - lastHover.x, point.y - lastHover.y) <= 6
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        beforeTouch(point)
        let pointerTouch = touch.type == .indirectPointer || !(event?.buttonMask ?? []).isEmpty
        fromMouse = Self.isMouseTouch(at: point, lastHover: lastHoverPoint(), pointerTouch: pointerTouch,
                                      began: now(), lastPress: lastMousePress())
        if fromMouse { onClick(.began, point) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard fromMouse, let touch = touches.first else { return }
        onClick(.moved, touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        if fromMouse {
            onClick(.ended, touch.location(in: self))
        } else {
            onTap(touch.location(in: nil))
        }
        fromMouse = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if fromMouse, let touch = touches.first { onClick(.cancelled, touch.location(in: self)) }
        fromMouse = false
    }
}

@Observable final class MouseModeState {
    var keyboardUp = false
    /// Development builds: the glasses' key positions on the phone, as JSON.
    var keyMap = ""
}

struct MouseModeView: View {
    let trackpadButton: ButtonFrame
    let keyboardButton: ButtonFrame
    let state: MouseModeState
    @State private var containerBottom: CGFloat = 0
    @State private var keyboardTop: CGFloat = .infinity
    private var keyboardOverlap: CGFloat { max(0, containerBottom - keyboardTop) }
    @AppStorage(GlassesMouseInput.enabledKey) private var mouseOn = false
    @State private var locked: Bool?
    private let status = GlassesMouseInput.shared.status
    private let glassesKeyboard = GlassesScreenKeyboard.shared

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            if !state.keyboardUp {
            Image(systemName: "computermouse")
                .font(.system(size: 56))
                .foregroundStyle(.white.opacity(0.8))
            }
            Text("Mouse on Glasses")
                .font(.title2.bold())
            if !state.keyboardUp {
            Text("The mouse moves the pointer on the glasses. Click to click, right-click copies what's selected, the wheel scrolls. The keyboard still types into the terminal.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.7))
            }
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
            // What the glasses' keyboard is doing and where its keys are, which
            // the phone's accessibility tree can say and the glasses can't.
            Text(verbatim: glassesKeyboard.isUp ? "kb up" : "kb down")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityIdentifier("glasses-kb-state")
                .accessibilityValue(state.keyMap)
            #endif
            Spacer()
            Button {
                // The shield takes the touch and toggles; see toggleKeyboard.
            } label: {
                Label(state.keyboardUp || glassesKeyboard.isUp ? "Hide Keyboard" : "Show Keyboard", systemImage: "keyboard")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("glasses-mouse-keyboard")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { keyboardButton.frame = $0 }
            Button {
                mouseOn = false
            } label: {
                Label("Use Trackpad", systemImage: "hand.point.up.left")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("glasses-use-trackpad")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { trackpadButton.frame = $0 }
        }
        .padding(28)
        .padding(.bottom, keyboardOverlap)
        .animation(.easeOut(duration: 0.2), value: keyboardOverlap)
        .background(GeometryReader { geo in
            let bottom = geo.frame(in: .global).maxY
            Color.clear
                .onAppear { containerBottom = bottom }
                .onChange(of: bottom) { containerBottom = bottom }
        })
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            if let top = KeyboardGeometry.top(from: note) { keyboardTop = top }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardTop = .infinity
        }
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
        return "hover \(status.hovers) · moves \(status.moves) · clicks \(status.clicks)\nphone \(phone) · glasses \(at) of \(size)"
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
