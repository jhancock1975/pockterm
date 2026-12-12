import Foundation

/// A named group of help topics.
struct HelpSection: Identifiable {
    let id = UUID()
    let title: LocalizedStringResource
    let topics: [HelpTopic]
}

/// The user-guide content. Written to be brief, task-focused, and jargon-light.
enum HelpContent {
    static let sections: [HelpSection] = [
        HelpSection(title: "Getting Started", topics: [welcome, addHost, keys]),
        HelpSection(title: "Using Pockterm", topics: [terminal, mosh, glasses, snippets, organize, importConfig]),
        HelpSection(title: "Files & Networking", topics: [sftp, forwarding]),
        HelpSection(title: "Security & Privacy", topics: [hostKeys, privacy]),
    ]

    static let welcome = HelpTopic(
        title: "Welcome to Pockterm",
        icon: "hand.wave",
        summary: "What Pockterm is and how it's organized",
        blocks: [
            .paragraph("Pockterm is a full-featured SSH client for iPhone. You can connect to servers, run an interactive terminal, transfer files over SFTP, and set up port-forwarding tunnels."),
            .paragraph("Use the tabs along the bottom to move between **Connections**, **Snippets**, **Keychain**, and **Port Forwarding**."),
            .paragraph("Everything stays on your device — see **Your Data & Privacy** for details."),
        ])

    static let addHost = HelpTopic(
        title: "Adding a Host",
        icon: "server.rack",
        summary: "Create a server you can connect to",
        blocks: [
            .heading("Create a host"),
            .bullets([
                "On the **Connections** tab, tap **+**, then **New Host**.",
                "Enter a **Label**, the **Address** (hostname or IP), and the **Port** (22 by default).",
                "Choose **Credentials** so Pockterm knows how to sign in. If you don't have any yet, tap **New Credentials**.",
                "Tap **Save**.",
                "Switch to **Credentials** at the top of the **Connections** tab to edit or delete saved usernames, passwords and keys.",
            ]),
            .heading("Host actions"),
            .bullets([
                "**Tap** a host to connect.",
                "**Swipe left** for Edit, Star, or Delete.",
                "**Swipe right** and tap **Files** to browse it over SFTP.",
            ]),
        ])

    static let keys = HelpTopic(
        title: "Credentials & SSH Keys",
        icon: "key.fill",
        summary: "How Pockterm signs you in",
        blocks: [
            .paragraph("**Credentials** are a username plus a way to authenticate — either a password or an SSH key."),
            .heading("Generate a key"),
            .bullets([
                "On the **Keychain** tab, tap **+**, choose **Generate Ed25519 Key…**, and give the key a label.",
                "Pockterm creates an Ed25519 key pair and stores the private key in the iOS Keychain.",
                "Tap the key to open it, then tap **Copy Public Key** or **Share Public Key** and add that line to the server's `~/.ssh/authorized_keys` file.",
            ]),
            .heading("Import a key you already have"),
            .bullets([
                "On the **Keychain** tab, tap **+** and choose **Import Existing Key…**",
                "Paste the whole private key file, including the BEGIN and END lines. Ed25519 and RSA keys in OpenSSH format are supported.",
                "Or tap **Choose File…** to pick the key out of Files.",
                "If the key has a passphrase, Pockterm asks for it once and stores it in the Keychain alongside the key.",
            ]),
            .paragraph("A key that starts `-----BEGIN RSA PRIVATE KEY-----` is in the older PEM format. Convert it with `ssh-keygen -p -f <file>` — that rewrites the file in place without changing the key — then import it."),
            .heading("Create credentials"),
            .bullets([
                "In a host's editor, choose **New Credentials**.",
                "Enter the username and pick **Password** or **Key**.",
                "For **Key**, select one of your keys.",
            ]),
        ])

    static let terminal = HelpTopic(
        title: "The Terminal",
        icon: "terminal",
        summary: "Connecting and working in a session",
        blocks: [
            .paragraph("Tap a host to open a terminal session."),
            .bullets([
                "The bar above the keyboard has **esc**, **ctrl**, **tab**, arrow keys, and more.",
                "Open several hosts at once — each session is a tab across the top. Tap its name to switch, or the red **✕** to close it.",
                "Tap the **snippet** button to run a saved command in the session.",
            ]),
            .heading("Customize the key bar"),
            .bullets([
                "Scroll the key bar to the end and tap **Customize** to reorder keys, remove them, or add more.",
                "You can also open it from **Settings → Key Bar**.",
            ]),
        ])

    static let mosh = HelpTopic(
        title: "Mosh",
        icon: "antenna.radiowaves.left.and.right",
        summary: "Keep a session alive across networks and sleep",
        blocks: [
            .paragraph("Mosh keeps a terminal session going when your phone switches between Wi-Fi and cellular, loses signal, or sleeps. Pockterm signs in over SSH as usual, starts **mosh-server** on the host, and then runs the terminal over mosh."),
            .heading("What the host needs"),
            .bullets([
                "**mosh-server** installed on the host. Pockterm can't install it for you. It comes in the **mosh** package: for example `sudo apt install mosh` on Debian or Ubuntu, or `brew install mosh` on a Mac.",
                "UDP ports **60000–61000** open to your phone, in the host's firewall and in any cloud security group. An open SSH port isn't enough, because mosh uses UDP.",
                "A UTF-8 locale on the host, such as `en_US.UTF-8` or `C.UTF-8`.",
            ]),
            .heading("Turn it on"),
            .bullets([
                "Edit the host, turn on **Use Mosh**, and tap **Save**.",
                "**UDP Ports** is for a firewall that opens only some UDP ports: give one port, such as `60001`, or a range, such as `60001:60010`. Leave it empty and mosh-server picks a port from 60000–61000.",
                "**Quit When Idle For** is how long mosh-server waits to hear from your phone before it ends the session. The default is 96 hours. iOS can close Pockterm in the background without telling the server, and this stops those sessions from running on the host forever.",
                "If the server goes quiet, the terminal shows **Last contact** and how long ago. It catches up by itself when the network comes back.",
            ]),
            .paragraph("For installing mosh on other systems, firewall settings, and everything else about mosh servers, see the official documentation at [mosh.org](https://mosh.org/#getting) and the [mosh FAQ](https://mosh.org/#faq)."),
        ])

    static let glasses = HelpTopic(
        title: "Glasses & External Displays",
        icon: "eyeglasses",
        summary: "Put the terminal on a bigger screen",
        blocks: [
            .paragraph("Connect video glasses such as VITURE, or a monitor or TV, and the terminal moves to that screen, full size. The phone keeps the keyboard and key bar, and where the terminal was it shows a trackpad for a pointer on the glasses, or the session's files."),
            .bullets([
                "There's nothing to turn on: connect the display and open a session.",
                "With no session open, or the session minimized, the glasses ask you to open one on your phone.",
                "Tap **AA** at the top to make the text on the glasses smaller or larger. Pockterm remembers the size, apart from the phone's pinch zoom.",
                "Tap the **clipboard** button at the top to paste into the terminal. On a keyboard, **⌘V** works too.",
                "On the trackpad, drag to move the pointer and tap to click. Tap, then drag, to select; double-tap selects a word and triple-tap a line. Tap with two fingers, or tap **Right-Click**, for Copy, Paste and Select All. Drag with two fingers to scroll.",
                "A Bluetooth mouse is off while the phone is the trackpad, so there is one pointer. Tap **Use Mouse** on the trackpad, or turn on **Bluetooth Mouse on Glasses** in Settings, and the phone shows Mouse Mode: the mouse moves the pointer on the glasses and the keyboard keeps typing. **Use Trackpad** switches back.",
                "When the program in the terminal uses the mouse (tmux with mouse on, vim, htop), clicks and scrolling go to it, and the menu adds **Right-Click in Program**. What the program copies lands on the iPhone's clipboard.",
                "**PgUp** and **PgDn** on the key bar page back through what scrolled off the glasses.",
                "If you hide the keyboard, tap the **keyboard** button at the top to bring it back.",
                "Disconnect the display and the terminal comes back to the phone.",
            ]),
        ])

    static let snippets = HelpTopic(
        title: "Snippets",
        icon: "text.badge.plus",
        summary: "Save and run reusable commands",
        blocks: [
            .paragraph("Snippets are commands you use often."),
            .bullets([
                "On the **Snippets** tab, tap **+** to save a command with a label.",
                "While connected, tap the snippet button in the terminal to run one.",
                "Give a host a **Startup Snippet** to run it automatically on connect.",
            ]),
        ])

    static let organize = HelpTopic(
        title: "Groups, Favorites & Search",
        icon: "folder",
        summary: "Keep a large host list tidy",
        blocks: [
            .bullets([
                "From the **Hosts** menu, choose **Manage Groups**. Groups can be nested, and a group's default credentials and port are inherited by its hosts.",
                "Assign a host to a group in the host editor.",
                "**Star** a host (swipe left) to pin it to a Favorites section.",
                "Pull down to **search** by label or address. Hosts you've used recently appear under Recents.",
            ]),
        ])

    static let importConfig = HelpTopic(
        title: "Importing from ssh_config",
        icon: "square.and.arrow.down",
        summary: "Bring in existing hosts",
        blocks: [
            .bullets([
                "From the **Hosts** menu, choose **Import from ssh_config**.",
                "Paste your config text, or tap **Choose File**.",
                "Review the detected hosts, turn off any you don't want, then tap **Import**.",
            ]),
            .paragraph("Pockterm reads the `Host`, `HostName`, `User`, and `Port` settings. Password credentials are created for each username so you can fill in the secret afterward."),
        ])

    static let sftp = HelpTopic(
        title: "Transferring Files (SFTP)",
        icon: "folder.badge.gearshape",
        summary: "Browse, download and upload files",
        blocks: [
            .paragraph("Every host has an SFTP file browser. SFTP runs over the same SSH connection, so there is nothing extra to set up."),
            .heading("Open the browser"),
            .bullets([
                "**Long-press a host** and choose **Browse Files**.",
                "Or set the host's **Protocol** to **SFTP (Files)**, and tapping it opens the browser instead of a terminal.",
                "Already in a session? Tap the **folder** button in the terminal's top bar.",
            ]),
            .heading("Download a file"),
            .bullets([
                "**Tap the file**, then choose **Download**.",
                "It opens in the share sheet, so you can send it anywhere \u{2014} choose **Save to Files** to keep it, including in **iCloud Drive**.",
            ]),
            .heading("Upload a file"),
            .bullets([
                "Tap **Upload** at the bottom of the browser, then choose **Files…** or **Photos & Videos…**.",
                "**Files…** opens the iPhone's own file picker, so you can upload straight from **iCloud Drive**, On My iPhone, or any other Files location. **Photos & Videos…** sends the originals from your photo library.",
                "Pick as many as you like. They land in the folder you are viewing, and the listing scrolls to show them.",
                "If a file with the same name is already there, Pockterm asks whether to **Replace** it or **Keep Both**. Keep Both adds a number, as in `IMG_0001 2.HEIC`.",
            ]),
            .heading("Manage files"),
            .bullets([
                "Tap a file, or the **⋯** beside a folder, to Rename it, change its **Permissions**, or Delete it.",
                "Tap the **folder** button at the top to create a folder. **Pull down** to refresh the listing.",
                "Tap **..** at the top to go up a directory.",
                "Tap the **sort** button to order the listing by **Name** or **Date**. Tapping the one already chosen flips between newest and oldest first. Pockterm remembers the choice.",
            ]),
            .paragraph("Transfers are streamed in chunks, so even a large file will not exhaust memory. While one runs, the path bar shows how much has transferred and the total size."),
        ])

    static let forwarding = HelpTopic(
        title: "Port Forwarding",
        icon: "arrow.left.arrow.right",
        summary: "Tunnel connections through SSH",
        blocks: [
            .paragraph("Port forwarding routes network connections through an SSH server."),
            .bullets([
                "**Local** — a port on your device forwards to a host the server can reach.",
                "**Remote** — a port on the server forwards back to your device.",
                "**Dynamic** — a SOCKS5 proxy on your device sends each connection through the server.",
            ]),
            .heading("Run a forward"),
            .bullets([
                "On the **Port Forwarding** tab, tap **+** to add one.",
                "**Tap a row** to edit it.",
                "Tap **▶** to start; the status shows when it's active. Tap **⏹** to stop.",
            ]),
        ])

    static let hostKeys = HelpTopic(
        title: "Verifying Host Keys",
        icon: "checkmark.shield",
        summary: "Trusting servers safely",
        blocks: [
            .paragraph("The first time you connect to a server, Pockterm shows its key **fingerprint** and asks you to accept it. This is called trust on first use."),
            .bullets([
                "Accept only if the fingerprint matches what you expect from the server's owner.",
                "Once accepted, the key is remembered and you won't be asked again.",
                "If a server later presents a **different** key, Pockterm warns you before continuing — this can mean the server was rebuilt, or that something is wrong.",
            ]),
        ])

    static let privacy = HelpTopic(
        title: "Your Data & Privacy",
        icon: "lock.shield",
        summary: "Where everything is stored",
        blocks: [
            .paragraph("Pockterm has no account, and your connection data stays on your device."),
            .bullets([
                "Hosts, groups, snippets, and forwards are stored on your device.",
                "Passwords and private keys are kept in the **iOS Keychain**.",
                "Trusted host keys are remembered on your device for the warnings described in **Verifying Host Keys**.",
                "Assistant conversations are kept on your device, one per host, so a chat is still there when you reconnect. Tap the bin in the assistant to delete one.",
            ]),
            .paragraph("The **AI Assistant** is the one exception: when you use it, the relevant terminal output (and any files you attach) is sent to the model provider you configure — Anthropic, OpenAI, OpenRouter, Hugging Face, Meta (Muse), or Google (Gemini) — using **your own API key**. Nothing is sent until you use the assistant, and your key is stored in the iOS Keychain. Review your provider's privacy policy for how they handle that data."),
        ])
}
