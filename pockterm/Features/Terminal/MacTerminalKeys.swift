#if targetEnvironment(macCatalyst)
import UIKit
import SwiftTerm

/// On the Mac, the text system turns a letter key into typed text before
/// `pressesBegan` sees it, and swallows Ctrl-letter outright, so Ctrl-C never
/// reached the shell and Option-B typed "∫" instead of Meta-B. Key commands
/// are matched before the text system, so Ctrl and Option combinations are
/// claimed here and sent as the bytes a terminal expects. They live on the
/// container rather than the terminal because SwiftTerm refuses every action
/// it doesn't know, and UIKit then asks the next responder up, this view.
extension TerminalHostContainer {
    private static let macKeys: [String] =
        (UnicodeScalar("a").value...UnicodeScalar("z").value).map { String(UnicodeScalar($0)!) }
        + ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
           " ", "[", "]", "\\", "-", "/", ".", ",", ";", "'", "`", "="]

    private static let macKeyCommands: [UIKeyCommand] = {
        var commands: [UIKeyCommand] = []
        for key in macKeys {
            if HardwareKeys.controlByte(Character(key)) != nil {
                commands.append(command(key, [.control]))
                commands.append(command(key, [.control, .alternate]))
            }
            commands.append(command(key, [.alternate]))
            commands.append(command(key, [.alternate, .shift]))
        }
        return commands
    }()

    private static func command(_ key: String, _ flags: UIKeyModifierFlags) -> UIKeyCommand {
        let command = UIKeyCommand(input: key, modifierFlags: flags,
                                   action: #selector(TerminalHostContainer.macModifiedKey(_:)))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    override var keyCommands: [UIKeyCommand]? {
        return (super.keyCommands ?? []) + Self.macKeyCommands
    }

    @objc func macModifiedKey(_ command: UIKeyCommand) {
        guard let terminal, let input = command.input, let ch = input.first else { return }
        let flags = command.modifierFlags
        let meta = flags.contains(.alternate)
        if flags.contains(.control) {
            guard let byte = HardwareKeys.controlByte(ch) else { return }
            terminal.send(data: (meta ? [0x1b, byte] : [byte])[...])
        } else if meta && terminal.optionAsMetaKey {
            let text = flags.contains(.shift) ? input.uppercased() : input
            terminal.send(data: ([0x1b] + Array(text.utf8))[...])
        } else {
            terminal.insertText(input)
        }
    }
}
#endif
