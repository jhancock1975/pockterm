# Changelog

What changed in each App Store release of Pockterm, newest first. The text
is the release's "What's New" from the App Store. Dates are the month each
version was prepared for review.

## 1.19.3 — December 2026 (in review)

- Mosh: the screen no longer freezes while a program keeps printing or redrawing.
- Copying several lines after the terminal gets narrower, for example when you rotate the phone, no longer brings along text that isn't on the screen.

The mosh freeze was found and diagnosed by supertedde (#65).

## 1.19.2 — December 2026

- Pockterm now works with servers where fish is your login shell. Before, it said tmux wasn't installed, mosh didn't start, and reconnecting didn't bring you back to your tmux session.

Reported and first fixed by Dmitry Mottl (#141, #142).

## 1.19.1 — December 2026

- Fixed port forwarding. Local and Dynamic tunnels stopped passing data, and a Remote tunnel closed the app when something connected to it. All three carry traffic now.
- A Remote tunnel tells you when the server refuses the port.
- Files says so when a server has no file transfer (SFTP), instead of waiting forever.

## 1.19 — December 2026

- Post-quantum SSH keys. Pockterm can now generate and import ssh-mldsa44-ed25519 keys, which pair ML-DSA-44 with Ed25519, and log in with them to OpenSSH servers that accept this key type. Keychain > + > Generate Post-Quantum Key.
- The key stays in your Keychain on this device, is available only while the device is unlocked and is never synced to iCloud. Passphrase-protected keys made with ssh-keygen import too.

## 1.18 — December 2026

- Post-quantum SSH. Pockterm now uses the post-quantum key exchange (ML-KEM-768 + X25519, the default in OpenSSH 10) when the server supports it, protecting your sessions against "harvest now, decrypt later" attacks. Needs iOS 26 or later.
- A shield in front of the session name shows how the connection was secured: green for post-quantum, grey for classical. Tap it for details.
- Settings > Post-quantum lists how each saved host last connected, and each host has a "Require post-quantum" switch that refuses classical servers.

## 1.17 — December 2026

- Glasses: a full keyboard drawn on the glasses screen, clicked with the mouse or trackpad pointer, with Ctrl, Meta (Alt), Esc, Tab and arrow keys. Touch typists can switch to the phone's keyboard and back at any time.
- The key bar's Ctrl, Meta and Esc now reach the terminal in every glasses mode.
- Updated libraries.

## 1.16 — December 2026

Updated a networking library and made small fixes.

## 1.15 — December 2026

Pockterm now runs natively on iPad.

- The terminal fills the whole screen, in portrait or landscape
- A sidebar lists Connections, Snippets, Keychain, Forwarding and Settings
- Works with a hardware keyboard, Ctrl keys included
- Open a second window: the session moves to whichever window you resume it in

Also: updated networking libraries.

## 1.14 — December 2026

- A mouse pointer on the glasses. Your phone becomes a trackpad: tap to click, drag to move, two fingers to scroll or right-click, tap then drag to select.
- Bluetooth mouse: off by default with glasses, so there's one pointer. Tap Use Mouse for Mouse Mode: the mouse reaches every corner of the glasses and clicks in programs like tmux and Herdr.
- What programs copy with OSC 52 (tmux, editors) now lands on the iPhone clipboard.
- The terminal stays on the glasses when you come back to the app.
- AI assistant: Google (Gemini) is a new provider, and when a provider account is out of credit, the assistant says so.
- Ctrl and Meta on a hardware keyboard work while a Chinese, Japanese or other non-Latin input source is on.
- After a reconnect, Pockterm returns to your tmux session even when tmux runs on its own socket (-L or -S).
- Mosh recovers when the network goes quiet for a while.
- Help's privacy text is translated again.

## 1.13 — December 2026

- Mosh: turn on Use Mosh for a host and its session keeps going when you switch between Wi-Fi and cellular or your phone sleeps. Pockterm starts mosh-server over SSH for you; the host only needs mosh installed.
- UDP Ports: if your firewall opens only some UDP ports, tell mosh which ones to use.
- Mosh servers you leave behind quit on their own after 96 idle hours. You can change this with Quit When Idle For.
- Self-Hosted AI: the AI assistant can use a model you run yourself with Ollama or llama.cpp. No API key needed.
- Fixed: tmux and other full-screen programs could draw garbled rows after a reconnect.

## 1.12 — November 2026

- Dropped connections reconnect on their own. If you were in tmux, Pockterm goes back into the same tmux session, even one you started yourself.
- Secure Enclave SSH keys: the private key never leaves your iPhone, and each connection is unlocked with Face ID.
- The Hosts tab is now Connections, with a new Credentials list for editing and deleting saved usernames, passwords and keys.
- Clearer messages when a server refuses a login.

## 1.11 — November 2026

- The AI Assistant can now use Meta (Muse) with your own API key, alongside Anthropic, OpenAI, OpenRouter and Hugging Face.
- AI Assistant settings have a new "Get an API key" link that opens the selected provider's key page.
- A new Customize key at the end of the key bar opens its settings, so you can reorder, remove or add keys.
- Library updates.

## 1.10 — November 2026

In the Keychain tab, tap a key to open it. You'll see the whole public key, with Copy Public Key and Share Public Key buttons for adding it to a server's authorized_keys file. The bundled libraries are also updated.

## 1.9.3 — November 2026

The Hide Keyboard button at the end of the key bar now puts the keyboard away. Tap the terminal to bring it back.

## 1.9.2 — October 2026

**Improvements**

- Messages that still showed in English in the other languages are now translated: the warning when a server's host key changes, credential errors on connect, the AI Assistant's errors, and some theme and font names.
- Updated the libraries Pockterm is built on.

## 1.9.1 — October 2026

**Fixed**

- Glasses and external displays now work on iOS 27. Plugging in video glasses like VITURE, or a monitor, used to just mirror the phone. Now the terminal fills that screen and the phone keeps the keyboard, as on iOS 26.

## 1.9 — October 2026

**New**

- Glasses and external displays. Plug in video glasses like VITURE, or a monitor or TV, and the terminal fills that screen while your phone keeps the keyboard and key bar and shows the session's files. The glasses get their own text size, the Paste button pastes into the terminal, and PgUp and PgDn page back through what scrolled off.
- Uploading is easy to find. The file browser has an Upload button: send files from Files or iCloud Drive, or photos and videos from your library, several at a time. Pockterm shows what landed and scrolls to it, and says why if something fails.
- File actions are a tap away. Tap a file, or the ⋯ beside a folder, to download, rename, change permissions or delete it.
- Pockterm is now open source, under the Apache 2.0 licence.

**Fixed**

- Taking your time over a new server's host key no longer makes the connection fail. It used to give up after ten seconds.
- Rejecting a host key now says so, instead of showing an error code.

## 1.8 — September 2026

**New**

- Sort files by date. The file browser has a Sort button: order by Name or Date, newest first. Tap the one already chosen to flip the order. Pockterm remembers your choice.
- See when every file changed. Each row in the file browser now shows its modification date and time next to its permissions and size.
- The built-in guide now covers importing a key you already have.

**Fixed**

- tmux no longer garbles the screen. Programs that redraw a lot inside tmux, such as emacs saving a file or paging through a buffer, could scramble lines, the emacs mode line especially.
- The cursor stops blinking when nothing is listening. Once the shell exits, the connection fails or the session is disconnected, the cursor holds still instead of inviting you to type. It blinks again if the session comes back.
- Pockterm is now built in the Swift 6 language mode, which catches threading mistakes when the app is compiled rather than when it runs.

## 1.7 — September 2026

**New**

- Bring a key you already have. Import an Ed25519 or RSA private key — pasted in, or picked from Files, with or without a passphrase — instead of generating one in Pockterm and adding it to every server by hand.
- A Backspace key that repeats. Hold it on the key bar and it keeps deleting, instead of one character per tap. If you had customised the key bar before this key existed, it has been added to your layout.
- Older servers connect. Pockterm now negotiates ssh-rsa host keys, group 14 key exchange and AES-CTR — often all that an unmaintained server or an appliance offers. Those connections used to fail outright, with nothing on screen to explain why.

**Fixed**

- An RSA server's fingerprint appears when you are asked to trust it. It used to show as "unknown" with no fingerprint at all — exactly when you need something to check.

## 1.6 — August 2026

**New**

- Nine more languages. Pockterm now speaks 14 — Italian, French, Greek, Russian, Ukrainian, Japanese, Korean, Hindi and Telugu join Spanish, Arabic, Hebrew and both Chinese scripts. Every string is translated, including the whole in-app guide.

**Fixed**

- The arrow keys are on screen. They used to sit past the right edge of the key bar, reachable only by swiping — and they are the keys you reach for most.
- Ports read as ports in every language. In Arabic a port of 8080 was shown as ٨٬٠٨٠. Ports and permissions now always use Latin digits, so they match what is in your server's config.
- Parts of the port-forwarding screen stayed in English whatever language you used. They are translated now.
- The AI assistant no longer reports an error when a command simply exits with a non-zero status. It now receives the command's output along with the status, so it can tell you what actually happened.

## 1.5 — August 2026

**Fixed**

- Full-screen tools now render properly. Pockterm was telling every server the terminal was 80 columns wide no matter its real size, so top, htop and vim wrapped each line onto two.
- The keyboard-dismiss button on the key bar is a proper, tappable chip again, and keys scroll underneath it instead of past it.
- The AI assistant can dismiss its keyboard, which used to cover most of the answer.

**New**

- Assistant conversations are kept per host, so reopening a server picks up where you left off — including after the app has been closed. Delete one at any time with the bin in the assistant. Conversations stay on your device.

## 1.4 — August 2026

**Now in your language**

- Pockterm is fully translated into Spanish, Arabic, Hebrew, Simplified Chinese and Traditional Chinese - every screen, the whole user guide, and every VoiceOver label.
- Arabic and Hebrew get a properly mirrored interface, while the terminal itself stays left-to-right, because that is how a server addresses its columns.

**Polish**

- A clearer theme picker, and a quieter close button on session tabs.

## 1.3 — August 2026

**Find your files faster**

- A help button in the SFTP browser explains how to download (long-press a file), how to upload, and how to move files to and from iCloud Drive.

**Keyboard fixes**

- The hide-keyboard button is now pinned to the right of the key bar, so it never scrolls out of reach. The other keys slide underneath it.

**Under the hood**

- Updated the terminal engine to the latest SwiftTerm.

## 1.2 — August 2026

**Files, front and centre**

- A host can now open straight into the SFTP file browser: choose SSH or SFTP when you add or edit it.
- Reach files from any live session with the new folder button in the terminal bar, or by long-pressing a host.

**Large transfers**

- Uploads and downloads now stream, so moving a big file no longer balloons memory.
- The browser shows real progress, with transferred and total size.

**Clearer setup**

- "Identity" is now "Credentials", and a host cannot be saved without them - no more discovering that at connect time.
- A dismiss button on the keyboard in the host editor, so the Port number pad is no longer a dead end.

Also: a redrawn app icon, including dark and tinted variants for iOS 18.

## 1.1 — July 2026

- Make the terminal yours — pick from built-in color themes and monospaced fonts, set per host.
- Pinch to zoom the terminal text, with a one-tap reset back to your default size.
- Switch themes live — change a session's theme on the fly, no reconnect.
- Stay connected — a configurable keep-alive holds idle sessions open as long as you want.

## 1.0 — July 2026

First release.
