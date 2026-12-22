import Testing
import UIKit
import SwiftTerm
@testable import pockterm

/// Collects what the terminal would send to the server. Not @MainActor, the
/// same as the app's TerminalDelegateProxy: SwiftTerm's delegate protocol
/// isn't actor-isolated.
private final class Capture: NSObject, TerminalViewDelegate {
    var bytes: [UInt8] = []
    func send(source: TerminalView, data: ArraySlice<UInt8>) { bytes += data }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func scrolled(source: TerminalView, position: Double) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// Records which object the system was told changed.
@MainActor
private final class DelegateSpy: NSObject, UITextInputDelegate {
    var senders: [AnyObject?] = []
    func selectionWillChange(_ textInput: UITextInput?) { senders.append(textInput as AnyObject?) }
    func selectionDidChange(_ textInput: UITextInput?) { senders.append(textInput as AnyObject?) }
    func textWillChange(_ textInput: UITextInput?) { senders.append(textInput as AnyObject?) }
    func textDidChange(_ textInput: UITextInput?) { senders.append(textInput as AnyObject?) }
    #if !targetEnvironment(macCatalyst)
    @available(iOS 18.4, *)
    func conversationContext(_ context: UIConversationContext?, didChange textInput: UITextInput?) {
        senders.append(textInput as AnyObject?)
    }
    #endif
}

@MainActor
private func terminal() -> (TerminalView, Capture) {
    let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let capture = Capture()
    view.terminalDelegate = capture
    return (view, capture)
}

@MainActor
private func proxy(for view: TerminalView) -> TerminalKeyboardProxy {
    let proxy = TerminalKeyboardProxy(frame: .zero)
    proxy.target = view
    return proxy
}

@Test @MainActor func typedTextReachesTheServer() {
    let (view, capture) = terminal()
    proxy(for: view).insertText("ls -la")
    #expect(capture.bytes == Array("ls -la".utf8))
}

@Test @MainActor func backspaceWithNothingBufferedSendsDEL() {
    let (view, capture) = terminal()
    proxy(for: view).deleteBackward()
    #expect(capture.bytes == [0x7f])
}

@Test @MainActor func aJapaneseCompositionSendsNothingUntilItCommits() {
    let (view, capture) = terminal()
    let proxy = proxy(for: view)
    proxy.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
    proxy.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
    #expect(capture.bytes.isEmpty)
    #expect(proxy.markedTextRange != nil)
    proxy.unmarkText()
    #expect(capture.bytes == Array("日本".utf8))
}

@Test @MainActor func theKeyBarTravelsWithTheTarget() {
    let (view, _) = terminal()
    let bar = UIView()
    view.inputAccessoryView = bar
    #expect(proxy(for: view).inputAccessoryView === bar)
}

@Test @MainActor func switchingTargetsSendsTypingToTheNewTerminal() {
    let (first, firstCapture) = terminal()
    let (second, secondCapture) = terminal()
    let proxy = proxy(for: first)
    proxy.target = second
    proxy.insertText("x")
    #expect(firstCapture.bytes.isEmpty)
    #expect(secondCapture.bytes == Array("x".utf8))
}

@Test @MainActor func theSystemHearsTerminalChangesAsComingFromTheProxy() {
    // The system only listens to its first responder, which is the proxy, so
    // the terminal's own change notifications have to arrive under its name.
    let (view, _) = terminal()
    let proxy = proxy(for: view)
    let spy = DelegateSpy()
    proxy.inputDelegate = spy
    view.inputDelegate?.textWillChange(view)
    #expect(spy.senders.count == 1)
    #expect(spy.senders.first! === proxy)
}

@Test @MainActor func withoutATargetTheProxyRefusesTheKeyboard() {
    #expect(!TerminalKeyboardProxy(frame: .zero).canBecomeFirstResponder)
}

// MARK: - Keyboard traits UIKit actually sees

@Test @MainActor func uikitSeesTheTerminalsKeyboardTraits() {
    // UIKit reads these through the Objective-C runtime. If it can't see them
    // it falls back to its defaults: autocorrect, predictive text and a
    // capital letter at the start of every line.
    let (view, _) = terminal()
    let proxy = proxy(for: view)
    for name in ["autocorrectionType", "autocapitalizationType", "spellCheckingType",
                 "smartQuotesType", "smartDashesType", "smartInsertDeleteType", "keyboardType"] {
        #expect(proxy.responds(to: NSSelectorFromString(name)), "\(name) invisible to UIKit")
    }
    #expect((proxy.value(forKey: "autocorrectionType") as? Int) == UITextAutocorrectionType.no.rawValue)
    #expect((proxy.value(forKey: "autocapitalizationType") as? Int) == UITextAutocapitalizationType.none.rawValue)
}

// MARK: - Paste

@Test @MainActor func pasteReachesTheTerminal() {
    // Cmd-V on a hardware keyboard and the three-finger paste gesture both
    // send paste: to the first responder, which in glasses mode is the proxy.
    let (view, capture) = terminal()
    UIPasteboard.general.string = "echo pasted"
    proxy(for: view).paste(nil)
    #expect(capture.bytes == Array("echo pasted".utf8))
}

@Test @MainActor func theSystemOffersPasteOnlyWithATerminal() {
    let paste = #selector(UIResponderStandardEditActions.paste(_:))
    let (view, _) = terminal()
    #expect(proxy(for: view).canPerformAction(paste, withSender: nil))
    #expect(!TerminalKeyboardProxy(frame: .zero).canPerformAction(paste, withSender: nil))
}

@Test @MainActor func pastedTextIsPlainByDefault() {
    let (view, capture) = terminal()
    view.paste(text: "ls")
    #expect(capture.bytes == Array("ls".utf8))
}

@Test @MainActor func pastedTextIsBracketedWhenTheAppAsks() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1b}[?2004h")   // zsh, bash and vim turn this on
    view.paste(text: "ls")
    #expect(capture.bytes == Array("\u{1b}[200~ls\u{1b}[201~".utf8))
}

// MARK: - Not taking the keyboard from something over the phone

/// Reports something presented over it, without the animation a real
/// presentation needs.
@MainActor
private final class Covered: UIViewController {
    var cover: UIViewController?
    override var presentedViewController: UIViewController? { cover }
}

@Test @MainActor func aSheetOverThePhoneKeepsItsKeyboard() throws {
    // Plugging the glasses in under the assistant used to hand its keyboard
    // to the proxy, so the question being typed went into the live shell.
    let scene = try #require(UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let root = Covered()
    window.rootViewController = root
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let (view, _) = terminal()
    let proxy = proxy(for: view)
    root.view.addSubview(proxy)
    defer { _ = proxy.resignFirstResponder() }

    root.cover = UIViewController()
    proxy.requestFocus()
    #expect(!proxy.isFirstResponder)

    // Once it's gone, Show Keyboard brings the keyboard back.
    root.cover = nil
    proxy.requestFocus()
    #expect(proxy.isFirstResponder)
}

// MARK: - Glasses pointer (#67)

@MainActor
private func pointerAtTopLeft(_ view: TerminalView) -> GlassesPointer {
    let pointer = GlassesPointer()
    pointer.target = view
    pointer.speed = 1
    pointer.move(dx: -100_000, dy: -100_000)
    return pointer
}

@MainActor
private func cellWidth(_ view: TerminalView) -> CGFloat {
    ("W" as NSString).size(withAttributes: [.font: view.font]).width
}

@Test @MainActor func clicksGoToAProgramThatAsksForTheMouse() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")      // button events, SGR encoding
    let pointer = pointerAtTopLeft(view)
    pointer.move(dx: cellWidth(view) * 3 + 1, dy: 0)
    pointer.press(.left)
    pointer.release(.left)
    #expect(String(decoding: capture.bytes, as: UTF8.self) == "\u{1B}[<0;4;1M\u{1B}[<0;4;1m")
}

@Test @MainActor func theWheelGoesToTheProgramAsButtonsFourAndFive() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let pointer = pointerAtTopLeft(view)
    pointer.scroll(lines: 1)
    pointer.scroll(lines: -2)
    #expect(String(decoding: capture.bytes, as: UTF8.self)
            == "\u{1B}[<64;1;1M\u{1B}[<65;1;1M\u{1B}[<65;1;1M")
}

@Test @MainActor func anyEventModeReportsPlainMotionOncePerCell() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1003h\u{1B}[?1006h")
    let pointer = pointerAtTopLeft(view)
    capture.bytes = []
    pointer.move(dx: cellWidth(view) + 1, dy: 0)
    pointer.move(dx: 1, dy: 0)                          // same cell: nothing new
    #expect(String(decoding: capture.bytes, as: UTF8.self) == "\u{1B}[<35;2;1M")
}

@Test @MainActor func withoutMouseReportingADragSelectsText() {
    let (view, capture) = terminal()
    view.feed(text: "hello world\r\n")
    let pointer = pointerAtTopLeft(view)
    pointer.press(.left)
    pointer.move(dx: cellWidth(view) * 4 + 1, dy: 0)
    pointer.release(.left)
    #expect(view.getSelection()?.hasPrefix("hell") == true)
    #expect(capture.bytes.isEmpty)
}

@Test @MainActor func aClickBeforeAnyMovementLandsInTheMiddle() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let pointer = GlassesPointer()
    pointer.target = view
    pointer.press(.left)
    let cell = pointer.screenCell()
    #expect(cell != nil)
    #expect(String(decoding: capture.bytes, as: UTF8.self)
            == "\u{1B}[<0;\((cell?.col ?? 0) + 1);\((cell?.row ?? 0) + 1)M")
}

// MARK: - Trackpad (#65)

@Test func slowStrokesAimAndFastOnesCrossTheGlasses() {
    #expect(TrackpadMath.gain(fingerSpeed: 0) == 1.2)
    #expect(TrackpadMath.gain(fingerSpeed: 100_000) == 4)
    #expect(TrackpadMath.gain(fingerSpeed: 750) > 1.2)
    #expect(TrackpadMath.gain(fingerSpeed: 750) < 4)
}

@Test func twoFingerScrollKeepsTheRemainderAndScrollsNaturally() {
    var scroll = TrackpadMath.Scroll(pointsPerLine: 10)
    #expect(scroll.lines(forFingerMove: 6) == 0)
    #expect(scroll.lines(forFingerMove: 6) == 1)      // 12: one line, 2 carried
    #expect(scroll.lines(forFingerMove: 28) == 3)     // 30: three lines
    #expect(scroll.lines(forFingerMove: -25) == -2)   // fingers up: down the history
    scroll.reset()
    #expect(scroll.lines(forFingerMove: 9) == 0)
}

@Test @MainActor func aTrackpadTapClicksTheProgramUnderThePointer() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let pointer = pointerAtTopLeft(view)
    let pad = TrackpadSurface()
    pad.pointer = pointer
    pointer.move(dx: cellWidth(view) * 2 + 1, dy: 0, scaled: false)
    pad.click()
    #expect(String(decoding: capture.bytes, as: UTF8.self) == "\u{1B}[<0;3;1M\u{1B}[<0;3;1m")
}

@MainActor
private func clickTimes(_ pointer: GlassesPointer, _ times: Int, startsDrag: Bool = false) {
    var clock: TimeInterval = 100
    pointer.now = { clock }
    for _ in 0..<times {
        pointer.press(.left, startsDrag: startsDrag)
        pointer.release(.left)
        clock += 0.2
    }
}

@Test @MainActor func aDoubleClickSelectsAWordAndATripleClickTheLine() {
    let (view, capture) = terminal()
    view.feed(text: "alpha bravo charlie\r\n")
    let pointer = pointerAtTopLeft(view)
    pointer.move(dx: cellWidth(view) * 7 + 1, dy: 1, scaled: false)    // in "bravo"
    clickTimes(pointer, 2)
    #expect(view.getSelection() == "bravo")
    clickTimes(pointer, 3)
    #expect(view.getSelection()?.hasPrefix("alpha bravo charlie") == true)
    #expect(capture.bytes.isEmpty)
}

@Test @MainActor func slowClicksAndDragStartsDontAddUp() {
    let (view, _) = terminal()
    view.feed(text: "alpha bravo charlie\r\n")
    let pointer = pointerAtTopLeft(view)
    pointer.move(dx: cellWidth(view) * 7 + 1, dy: 1, scaled: false)
    clickTimes(pointer, 2, startsDrag: true)                            // tap, then drag twice
    #expect(view.getSelection() == nil || view.getSelection() == "")
    var clock: TimeInterval = 0
    pointer.now = { clock }
    pointer.press(.left); pointer.release(.left)
    clock += 1                                                          // too slow for a double
    pointer.press(.left); pointer.release(.left)
    #expect(view.getSelection() == nil || view.getSelection() == "")
}

@Test @MainActor func trackpadMovementIsNotScaledAgainByTheMouseSpeed() {
    let (view, _) = terminal()
    let pointer = pointerAtTopLeft(view)
    pointer.speed = 3
    pointer.move(dx: 10, dy: 5, scaled: false)
    #expect(pointer.location == CGPoint(x: 10, y: 5))
}

// MARK: - Terminal host handoff (blank glasses after returning to the app)

@Test @MainActor func aContainerLeavingItsWindowHandsTheTerminalBack() {
    let (view, _) = terminal()
    let glassesWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
    let phoneWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let glasses = TerminalHostContainer()
    glasses.avoidsKeyboard = false
    let phone = TerminalHostContainer()
    glassesWindow.addSubview(glasses)
    phoneWindow.addSubview(phone)
    glasses.adopt(view)
    // The phone's last update takes the terminal back, then the phone's
    // container goes away.
    phone.adopt(view)
    #expect(view.superview === phone)
    phone.removeFromSuperview()
    #expect(view.superview === glasses)
    #expect(view.window === glassesWindow)
}

@Test @MainActor func aContainerArrivingTakesAnOrphanedTerminal() {
    let (view, _) = terminal()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
    let old = TerminalHostContainer()
    old.adopt(view)                                     // never on screen
    let glasses = TerminalHostContainer()
    glasses.adopt(view)
    old.adopt(view)                                     // a stale update steals it
    window.addSubview(glasses)
    #expect(view.superview === glasses)
}

@Test @MainActor func aProgramsCopyReachesTheClipboard() {
    let session = TerminalDelegateProxy()
    let marker = "osc52-\(UUID().uuidString)"
    session.clipboardCopy(source: TerminalView(frame: .zero), content: Data(marker.utf8))
    #expect(UIPasteboard.general.string == marker)
}

@Test @MainActor func thePointerLeavesATerminalThatIsBackOnThePhone() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let phone = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    phone.addSubview(view)
    let pointer = GlassesPointer()
    pointer.target = view
    pointer.move(dx: 10, dy: 10)
    pointer.press(.left)
    pointer.release(.left)
    #expect(pointer.location == nil)
    #expect(capture.bytes.isEmpty)
}

// MARK: Ctrl and Meta under a non-Latin input source

/// Under Zhuyin the C key's characters are "ㄏ": Ctrl-C has to come from the
/// physical key.
@Test func controlUnderZhuyinComesFromThePhysicalKey() {
    #expect(HardwareKeys.bytes(characters: "ㄏ", keyCode: 6, control: true, meta: false, shift: false) == [0x03])
    #expect(HardwareKeys.bytes(characters: "ㄅ", keyCode: 30, control: false, meta: false, shift: false) == nil)
    // Ctrl-[ is Escape, Ctrl-Space is NUL (Emacs set-mark).
    #expect(HardwareKeys.bytes(characters: "」", keyCode: 47, control: true, meta: false, shift: false) == [0x1b])
    #expect(HardwareKeys.bytes(characters: "　", keyCode: 44, control: true, meta: false, shift: false) == [0x00])
}

@Test func metaUnderZhuyinSendsEscapeAndTheLatinKey() {
    #expect(HardwareKeys.bytes(characters: "ㄌ", keyCode: 27, control: false, meta: true, shift: false)
            == [0x1b, UInt8(ascii: "x")])
    #expect(HardwareKeys.bytes(characters: "ㄌ", keyCode: 27, control: false, meta: true, shift: true)
            == [0x1b, UInt8(ascii: "X")])
    #expect(HardwareKeys.bytes(characters: "ㄏ", keyCode: 6, control: true, meta: true, shift: false) == [0x1b, 0x03])
}

/// Latin layouts keep their own letters: Dvorak's Ctrl-C is on the I key, and
/// SwiftTerm already gets it right from the characters.
@Test func latinKeysAreLeftToSwiftTerm() {
    #expect(HardwareKeys.bytes(characters: "c", keyCode: 12, control: true, meta: false, shift: false) == nil)
    #expect(HardwareKeys.bytes(characters: "x", keyCode: 27, control: false, meta: true, shift: false) == nil)
    #expect(HardwareKeys.bytes(characters: "ㄏ", keyCode: 6, control: false, meta: false, shift: false) == nil)
    // A key with no Latin equivalent (F1) is left alone too.
    #expect(HardwareKeys.bytes(characters: "\u{F704}", keyCode: 58, control: true, meta: false, shift: false) == nil)
}

// MARK: - Bluetooth mouse setting

/// Off (the default): a Bluetooth mouse neither moves nor clicks, so the
/// trackpad's pointer is the only one. On: it does both. A release always
/// goes through, so switching off mid-drag leaves no button held.
@Test @MainActor func theBluetoothMouseOnlyWorksWhenSwitchedOn() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let pointer = GlassesPointer()
    pointer.target = view
    let mouse = GlassesMouseInput()
    mouse.pointer = pointer
    var on = false
    mouse.isEnabled = { on }

    mouse.moved(dx: 50, dy: 50)
    mouse.button(.left, isPressed: true)
    mouse.scrolled(3)
    #expect(pointer.location == nil)
    #expect(capture.bytes.isEmpty)

    on = true
    mouse.moved(dx: 50, dy: -50)
    #expect(pointer.location != nil)
    mouse.button(.left, isPressed: true)
    on = false
    mouse.button(.left, isPressed: false)
    let sent = String(decoding: capture.bytes, as: UTF8.self)
    #expect(sent.hasSuffix("M") == false && sent.contains("M") && sent.hasSuffix("m"), "sent \(sent.debugDescription)")
}

@Test func theBluetoothMouseIsOffUntilChosen() {
    let defaults = UserDefaults(suiteName: "mouse-default-\(UUID())")!
    #expect(defaults.bool(forKey: GlassesMouseInput.enabledKey) == false)
}

/// In Mouse Mode the phone's pointer places the glasses pointer at the same
/// fraction of the screen, edges included, and the mouse's raw movement is
/// ignored meanwhile so it doesn't move twice.
@Test @MainActor func mouseModeFollowsThePhonesPointer() {
    let (view, _) = terminal()
    let pointer = GlassesPointer()
    pointer.target = view
    let mouse = GlassesMouseInput()
    mouse.pointer = pointer
    mouse.isEnabled = { true }
    var clock: TimeInterval = 100
    mouse.now = { clock }

    mouse.hovered(fractionX: 0.5, fractionY: -0.2)
    #expect(pointer.location?.y == 0)
    #expect(pointer.location?.x == view.bounds.width / 2)
    mouse.moved(dx: 0, dy: -40)
    #expect(pointer.location?.y == 0)

    mouse.hovered(fractionX: 1.3, fractionY: 1.3)
    #expect(pointer.location == CGPoint(x: view.bounds.width - 1, y: view.bounds.height - 1))

    // No hover for a while (the phone's pointer is locked): raw movement again.
    clock += 1
    mouse.moved(dx: 0, dy: 40)
    #expect(pointer.location!.y < view.bounds.height - 1)
    mouse.stopHover()
    #expect(!mouse.status.followsPhone)
}

/// The top of the glasses is where the phone's pointer meets the top of the
/// safe area (below the Dynamic Island), not the top of the screen it can't
/// reach.
@Test @MainActor func mouseModeMapsTheSafeAreaToTheGlasses() {
    let bounds = CGRect(x: 0, y: 0, width: 440, height: 956)
    let safe = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
    let top = MouseModeController.fraction(of: CGPoint(x: 220, y: 74), in: bounds, safeArea: safe)
    #expect(top.y == 0)
    #expect(top.x == 0.5)
    #expect(MouseModeController.fraction(of: CGPoint(x: 220, y: 70), in: bounds, safeArea: safe).y < 0)
    #expect(MouseModeController.fraction(of: CGPoint(x: 428, y: 910), in: bounds, safeArea: safe) == CGPoint(x: 1, y: 1))
}

/// Mouse Mode's shield: a touch from the mouse (iOS turns the phone
/// pointer's click into a touch) is a click on the glasses; a finger's isn't.
@Test func mouseModeTellsAClickFromAFinger() {
    let hover = CGPoint(x: 200, y: 300)
    // Where the pointer last hovered: the mouse clicking.
    #expect(ClickShield.isMouseTouch(at: CGPoint(x: 202, y: 301), lastHover: hover, pointerTouch: false, began: 10, lastPress: nil))
    // A pointer touch, or a button just pressed.
    #expect(ClickShield.isMouseTouch(at: .zero, lastHover: nil, pointerTouch: true, began: 10, lastPress: nil))
    #expect(ClickShield.isMouseTouch(at: .zero, lastHover: nil, pointerTouch: false, began: 10, lastPress: 9.9))
    // A finger: somewhere else, with no button.
    #expect(!ClickShield.isMouseTouch(at: CGPoint(x: 220, y: 800), lastHover: hover, pointerTouch: false, began: 10, lastPress: nil))
    #expect(!ClickShield.isMouseTouch(at: CGPoint(x: 220, y: 800), lastHover: nil, pointerTouch: false, began: 10, lastPress: 5))
}

/// The mouse's click, arriving as a touch, reaches a program that asked for
/// mouse reports (Herdr, tmux, emacs) as one press and one release, even when
/// iOS also reports the mouse button.
@Test @MainActor func aClickFromThePhonesPointerReachesTheProgram() {
    let (view, capture) = terminal()
    view.feed(text: "\u{1B}[?1000h\u{1B}[?1006h")
    let pointer = GlassesPointer()
    pointer.target = view
    let mouse = GlassesMouseInput()
    mouse.pointer = pointer
    mouse.isEnabled = { true }

    mouse.touchClick(.began, fractionX: 0, fractionY: 0)
    mouse.button(.left, isPressed: true)
    mouse.touchClick(.ended, fractionX: 0, fractionY: 0)
    mouse.button(.left, isPressed: false)
    let sent = String(decoding: capture.bytes, as: UTF8.self)
    #expect(sent == "\u{1B}[<0;1;1M\u{1B}[<0;1;1m", "sent \(sent.debugDescription)")
}

// MARK: - KeyboardGeometry (assistant / glasses input-bar avoidance)

/// An iPad window that does not start at the screen's origin, as in iPadOS
/// windowing: the docked keyboard's top must come out in window coordinates.
@Test func keyboardTopIsConvertedIntoTheWindow() {
    let keyboard = CGRect(x: 0, y: 1031, width: 1032, height: 345)
    let windowOrigin = CGPoint(x: 120, y: 200)
    let top = KeyboardGeometry.top(of: keyboard, screenWidth: 1032) {
        $0.offsetBy(dx: -windowOrigin.x, dy: -windowOrigin.y)
    }
    #expect(top == 831)
}

@Test func fullScreenWindowKeepsTheRawKeyboardTop() {
    let keyboard = CGRect(x: 0, y: 1031, width: 1032, height: 345)
    #expect(KeyboardGeometry.top(of: keyboard, screenWidth: 1032) { $0 } == 1031)
}

@Test func floatingKeyboardCoversNothing() {
    let floating = CGRect(x: 300, y: 600, width: 320, height: 260)
    #expect(KeyboardGeometry.top(of: floating, screenWidth: 1032) { $0 } == .infinity)
}
