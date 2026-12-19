import SwiftUI
import UIKit
import SwiftTerm

/// The terminal's keyboard accessory bar: a horizontally scrollable row of
/// keys with a latching ctrl and meta, typematic repeat on movement keys, and
/// a user-customizable layout (see `KeyBarConfig`).
final class KeyBarView: UIInputView, UIInputViewAudioFeedback {
    private weak var terminalView: TerminalView?
    /// Glasses mode: PgUp and PgDn scroll the terminal itself, since nothing
    /// on the glasses can be swiped. See `KeyBarKey.localScroll`.
    var scrollsLocally = false {
        didSet {
            glassesButton.isHidden = !scrollsLocally
            dismissLeadingPlain?.isActive = !scrollsLocally
            dismissLeadingAfterGlasses?.isActive = scrollsLocally
        }
    }
    private var dismissLeadingPlain: NSLayoutConstraint?
    private var dismissLeadingAfterGlasses: NSLayoutConstraint?
    /// Glasses mode: switches to the keyboard drawn on the glasses.
    private lazy var glassesButton: UIButton = {
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.gray()
        config.baseForegroundColor = .label
        config.background.backgroundColor = UIColor(white: 0.28, alpha: 1)
        config.cornerStyle = .medium
        config.image = UIImage(systemName: "eyeglasses",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
        config.imagePadding = 5
        config.attributedTitle = AttributedString(
            String(localized: "Glasses"), attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15)]))
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        config.titleLineBreakMode = .byClipping
        button.configuration = config
        button.accessibilityLabel = String(localized: "Glasses Keyboard")
        button.accessibilityIdentifier = "keybar-glasses-keyboard"
        button.isHidden = true
        button.addTarget(self, action: #selector(switchToGlassesKeyboard), for: .touchDown)
        return button
    }()
    /// Whoever is showing this bar, when it isn't the terminal: in glasses
    /// mode, the phone's TerminalKeyboardProxy. Set and cleared by the proxy.
    weak var keyboardOwner: UIResponder?
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    /// Sits above the scroll view on the trailing edge so the keys pass beneath
    /// it. Dismissing the keyboard must never require scrolling to find it.
    private let dismissPad = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private var ctrlButton: HighlightButton?
    private var metaButton: HighlightButton?

    private var repeatTimer: Timer?
    private var repeatDelayTask: Task<Void, Never>?

    var enableInputClicksWhenVisible: Bool { true }

    init(terminalView: TerminalView) {
        self.terminalView = terminalView
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 48), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        // Never mirrors in Hebrew or Arabic. The arrow keys have to keep
        // pointing where they actually send, the key order matches a physical
        // keyboard, and the dismiss pad below is positioned on the trailing
        // edge — which would jump to the left under RTL. See
        // Localization/LeftToRight.swift.
        semanticContentAttribute = .forceLeftToRight

        // No scroll indicator. It sat as a bright bar under the keys, and a
        // strip of chrome that thick directly above the keyboard reads as a
        // control rather than as a hint that the bar scrolls.
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .horizontal
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        // Pinned dismiss button, added after the scroll view so it draws on top.
        let dismiss = makeButton(for: .hideKeyboard)
        dismissPad.translatesAutoresizingMaskIntoConstraints = false
        dismissPad.contentView.addSubview(dismiss)
        glassesButton.translatesAutoresizingMaskIntoConstraints = false
        dismissPad.contentView.addSubview(glassesButton)
        dismissLeadingPlain = dismiss.leadingAnchor.constraint(equalTo: dismissPad.leadingAnchor, constant: 6)
        dismissLeadingAfterGlasses = dismiss.leadingAnchor.constraint(equalTo: glassesButton.trailingAnchor, constant: 5)
        dismissLeadingPlain?.isActive = true
        addSubview(dismissPad)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -6),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor, constant: -10),

            // Full bar height, so a key sliding under it disappears cleanly
            // rather than showing slivers above and below.
            dismissPad.topAnchor.constraint(equalTo: topAnchor),
            dismissPad.bottomAnchor.constraint(equalTo: bottomAnchor),
            dismissPad.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            dismiss.trailingAnchor.constraint(equalTo: dismissPad.trailingAnchor, constant: -6),
            dismiss.centerYAnchor.constraint(equalTo: dismissPad.centerYAnchor),
            glassesButton.leadingAnchor.constraint(equalTo: dismissPad.leadingAnchor, constant: 6),
            glassesButton.centerYAnchor.constraint(equalTo: dismissPad.centerYAnchor),
        ])

        reloadKeys()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reloadKeys),
                           name: KeyBarConfig.changedNotification, object: nil)
        // SwiftTerm posts these when a latched modifier is consumed.
        center.addObserver(self, selector: #selector(syncModifierButtons),
                           name: Notification.Name("SwiftTerm.TerminalView.controlModifierReset"),
                           object: nil)
        center.addObserver(self, selector: #selector(syncModifierButtons),
                           name: Notification.Name("SwiftTerm.TerminalView.metaModifierReset"),
                           object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 48)
    }

    // MARK: Layout

    @objc private func reloadKeys() {
        cancelRepeat()
        ctrlButton = nil
        metaButton = nil
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        // hideKeyboard is pinned separately now; a saved layout from before that
        // change still contains it, so drop it here rather than draw it twice.
        for key in KeyBarConfig.load() where key != .hideKeyboard {
            let button = makeButton(for: key)
            stack.addArrangedSubview(button)
            if key == .esc {
                // Breathing room so esc is hard to fat-finger into ctrl.
                stack.setCustomSpacing(10, after: button)
            }
        }
        // Always last and not part of the saved layout, so it can't be removed
        // and the way back into Key Bar settings is never lost. A labelled key,
        // not a long-press: hidden gestures read as missing features.
        stack.addArrangedSubview(makeCustomizeButton())
    }

    private func makeCustomizeButton() -> UIButton {
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.gray()
        config.baseForegroundColor = .label
        config.background.backgroundColor = UIColor(white: 0.28, alpha: 1)
        config.cornerStyle = .medium
        config.image = UIImage(systemName: "slider.horizontal.3",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
        config.imagePadding = 6
        config.attributedTitle = AttributedString(
            String(localized: "Customize"),
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15)]))
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        // One line. A wrappable title leaves the button's width free, and Auto
        // Layout spent the slack on esc and ctrl, pushing the arrows off-screen.
        config.titleLineBreakMode = .byClipping
        button.configuration = config
        button.accessibilityLabel = String(localized: "Customize Key Bar")
        button.addTarget(self, action: #selector(openKeyBarSettings), for: .touchUpInside)
        return button
    }

    /// Presents Key Bar settings over whichever screen holds the keyboard: the
    /// terminal's on the phone, or the phone's proxy in glasses mode (the
    /// terminal itself is then on the glasses).
    @objc private func openKeyBarSettings() {
        let window = (keyboardOwner as? UIView)?.window ?? terminalView?.window
        guard var presenter = window?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        dismissKeyboard()
        presenter.present(UIHostingController(rootView: KeyBarSettingsSheet()), animated: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Let the last key scroll clear of the pinned button instead of ending
        // up permanently underneath it.
        let reserved = dismissPad.bounds.width
        if scrollView.contentInset.right != reserved {
            scrollView.contentInset.right = reserved
        }
    }

    private func makeButton(for key: KeyBarKey) -> UIButton {
        let button = HighlightButton(type: .system)
        // Every button here is sized by constraints, so none of them may keep
        // its autoresizing mask. UIStackView clears this for the keys it
        // arranges; the pinned dismiss button is added with a plain addSubview
        // and would otherwise lay out at zero size, leaving a bare sliver of
        // blur where the chip should be.
        button.translatesAutoresizingMaskIntoConstraints = false
        var config = UIButton.Configuration.gray()
        config.baseForegroundColor = .label
        config.background.backgroundColor = UIColor(white: 0.28, alpha: 1)
        config.cornerStyle = .medium
        if let title = key.title {
            config.attributedTitle = AttributedString(
                title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15)]))
        }
        if let symbol = key.systemImage {
            config.image = UIImage(systemName: symbol,
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
        }
        // Generous hit area; esc gets extra width so it's easy to hit. It is
        // not as wide as it looks it could be: esc plus ctrl plus the four
        // arrows is the whole visible bar on a 375 pt iPhone, and the arrows
        // losing their place there costs more than esc losing a few points.
        let horizontalPad: CGFloat = key == .esc ? 14 : 10
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: horizontalPad,
                                                       bottom: 8, trailing: horizontalPad)
        button.configuration = config
        // Icon keys otherwise fall back to the SF Symbol's own name, so
        // VoiceOver reads "delete.left" and "arrow.right.to.line.compact".
        // displayName is the localized key name already shown in Settings.
        button.accessibilityLabel = key.displayName
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: key == .esc ? 54 : 44).isActive = true

        switch key {
        case .ctrl:
            ctrlButton = button
            button.addTarget(self, action: #selector(toggleCtrl), for: .touchDown)
        case .meta:
            metaButton = button
            button.addTarget(self, action: #selector(toggleMeta), for: .touchDown)
        case .hideKeyboard:
            button.addTarget(self, action: #selector(hideKeyboard), for: .touchDown)
        default:
            button.key = key
            button.addTarget(self, action: #selector(keyDown(_:)), for: .touchDown)
            if key.repeats {
                for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit] {
                    button.addTarget(self, action: #selector(keyUp), for: event)
                }
            }
        }
        return button
    }

    // MARK: Key actions

    @objc private func keyDown(_ sender: HighlightButton) {
        guard let key = sender.key else { return }
        if key.repeats {
            startRepeating { [weak self] in self?.fire(key) }
        } else {
            fire(key)
        }
    }

    @objc private func keyUp() {
        cancelRepeat()
    }

    private func fire(_ key: KeyBarKey) {
        UIDevice.current.playInputClick()
        guard let terminalView else { return }
        let applicationCursor = terminalView.getTerminal().applicationCursor
        if let direction = key.localScroll(applicationCursor: applicationCursor,
                                           scrollsLocally: scrollsLocally) {
            if direction == .up { terminalView.pageUp() } else { terminalView.pageDown() }
        } else if let text = key.insertedText {
            // Through insertText so a latched ctrl/meta applies to it.
            terminalView.insertText(text)
        } else if let bytes = key.bytes(applicationCursor: applicationCursor) {
            terminalView.send(bytes)
        }
    }

    @objc private func toggleCtrl() {
        UIDevice.current.playInputClick()
        terminalView?.controlModifier.toggle()
        syncModifierButtons()
    }

    @objc private func toggleMeta() {
        UIDevice.current.playInputClick()
        terminalView?.metaModifier.toggle()
        syncModifierButtons()
    }

    @objc private func syncModifierButtons() {
        ctrlButton?.setHighlightedState(terminalView?.controlModifier ?? false)
        metaButton?.setHighlightedState(terminalView?.metaModifier ?? false)
    }

    @objc private func switchToGlassesKeyboard() {
        UIDevice.current.playInputClick()
        // Puts the phone's keyboard away (through the notification) and the glasses' up.
        GlassesScreenKeyboard.shared.switchToGlasses()
    }

    @objc private func hideKeyboard() {
        UIDevice.current.playInputClick()
        dismissKeyboard()
    }

    /// Takes the keyboard down by resigning whoever holds it: the terminal on
    /// the phone, or TerminalKeyboardProxy in glasses mode. Not a nil-targeted
    /// `sendAction(resignFirstResponder)`: that lands on some other UIView in
    /// the responder chain, which "handles" it (every responder implements
    /// resignFirstResponder) and leaves the terminal focused, so the button
    /// did nothing at all.
    func dismissKeyboard() {
        if let keyboardOwner, keyboardOwner.isFirstResponder {
            _ = keyboardOwner.resignFirstResponder()
        } else {
            _ = terminalView?.resignFirstResponder()
        }
    }

    // MARK: Typematic

    private func startRepeating(_ action: @escaping () -> Void) {
        cancelRepeat()
        action()
        repeatDelayTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                    action()
                }
            }
        }
    }

    private func cancelRepeat() {
        repeatDelayTask?.cancel()
        repeatDelayTask = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}

/// Button that remembers its key and can show a "latched" tint.
private final class HighlightButton: UIButton {
    var key: KeyBarKey?

    func setHighlightedState(_ active: Bool) {
        configuration?.background.backgroundColor =
            active ? tintColor : UIColor(white: 0.28, alpha: 1)
    }
}
