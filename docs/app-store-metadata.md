# Pockterm — App Store Connect metadata (draft)

Paste these into App Store Connect. Character limits noted; tighten to taste.

## Name (max 30)
Pockterm — SSH & SFTP Client

## Subtitle (max 30)
Terminal, keys & AI assistant

## Promotional text (max 170, editable anytime without review)
New: Pockterm runs natively on iPad, with a full-screen terminal, a sidebar, landscape and hardware keyboards. Free and open source.

## Description (max 4000)
Pockterm is a native SSH and SFTP client built for iPhone and iPad. Free and open source.

CONNECT
- SSH into your servers with passwords or Ed25519/RSA keys
- Trusted host-key verification warns you if a server's key ever changes
- Multiple live sessions; minimize one and pick it back up from the tab bar
- Mosh support: sessions survive network changes and sleep

BIG SCREEN
- Plug in video glasses like VITURE, or a monitor or TV, and the terminal fills that screen
- Your phone keeps the keyboard and key bar, and shows the session's files where the terminal was
- Its own text size for the glasses, a Paste button, and PgUp/PgDn through the scrollback
- A mouse pointer on the glasses: use the phone as a trackpad, or a Bluetooth mouse

MANAGE
- Organize hosts into groups
- Save reusable command snippets
- Generate and store SSH keys in the iOS Keychain
- Set up local and remote port forwards

TRANSFER
- Browse, upload, and download files over SFTP
- Upload from Files, iCloud Drive or your photo library, several files at once

AI ASSISTANT (optional)
- Ask an AI assistant about terminal output and get suggested commands
- Bring your own API key: Anthropic, OpenAI, OpenRouter, Hugging Face, Meta (Muse), or Google (Gemini)
- Or run your own model with Ollama or llama.cpp, no key needed
- Off by default; you're told which provider receives data before anything is sent

PRIVACY
- No account, no Pockterm servers, no tracking or analytics
- Credentials and keys live in the iOS Keychain
- Your connection data stays on your device

OPEN SOURCE
- The full source is on GitHub under the Apache 2.0 licence: github.com/jhancock1975/pockterm

## Keywords (max 100, comma-separated, no spaces)
shell,console,server,vps,raspberry,pi,tunnel,port,scp,remote,bash,homelab,glasses,viture,mosh,llm

The app name already carries ssh, sftp and client, and Apple indexes the name, so they stay
out of the keywords. Every locale has its own set (with mosh and llm), each under 100
characters. Brand names (OpenAI, ChatGPT, Gemini, Claude) stay out: guideline 2.3.7 treats
other companies' trademarks there as keyword stuffing. They belong in the description, where
they say what the app works with. (viture has been in since 1.9 and passed review.)

## Support URL
https://pockterm.com

## Marketing URL (optional)
https://pockterm.com

## Privacy Policy URL (required)
https://pockterm.com/privacy.html

## Category
Primary: Developer Tools    Secondary: Utilities

## Age Rating
4+ (no objectionable content). Note: the app connects to arbitrary user servers, but that
is user-supplied content, not app content.

---

## App Review Notes (CRITICAL — put in the "Notes" field)
<!-- As submitted for 1.15. Apple caps this field at 4000 characters, so drop the oldest New in paragraph when adding one. -->
Pockterm is an SSH/SFTP client. To review the core functionality you need a server to connect to. A demo SSH host is standing by:

    Host: <DEMO_HOST_IP>
    Port: 22
    Username: demo
    Password: <DEMO_HOST_PASSWORD>

Steps: open the Connections tab (called Hosts before 1.12), tap +, choose New Host, enter the address, then tap New Credentials, enter the username, choose Password, enter the password and Save. Back on the host, set Credentials to the ones you just made and Save. Tap the host and accept its host key. You will get a live shell. There is no time limit on the host-key prompt; take as long as you like to read it.

New in 1.19.3: two fixes. A mosh session keeps drawing while a program prints nonstop, and copying after the terminal gets narrower takes only what is on screen. Nothing new to set up.
New in 1.19.2: tmux, mosh and reconnecting to a tmux session work on servers whose login shell is fish. Nothing new to set up.
New in 1.19.1: fixes for port forwarding (Local, Dynamic and Remote tunnels carry data again) and a clear message in Files when a server has no SFTP. Nothing new to set up.
New in 1.19: post-quantum SSH user keys (ssh-mldsa44-ed25519, ML-DSA-44 paired with Ed25519). Keychain tab, +, Generate Post-Quantum Key: the sheet explains that the key is kept in the Keychain on the device (Apple's Secure Enclave does not currently support these key types) and the key appears in the list; its detail screen shows the public key with Copy and Share. Logging in with it needs a server that accepts this key type; the demo host is set up for password login, so this step can be skipped.
New in 1.18: post-quantum SSH key exchange (mlkem768x25519-sha256, iOS 26+). A shield in front of the session name shows green when the connection used it and grey when it was classical; tapping it explains which. Settings > Post-quantum lists every saved host's last key exchange, and each host has a "Require post-quantum" switch that refuses classical servers. The review demo host runs OpenSSH 10, so the green shield shows on connect.
New in 1.16: the AI Assistant is switched off when the App Store region is China mainland: no Settings row, no button on the terminal, and nothing is sent to any model. Everywhere else, Hong Kong, Macau and Taiwan included, it is unchanged. Also an updated networking library.
New in 1.15: Pockterm runs natively on iPad. Everything above works the same there; the tabs sit in a bar at the top, and the sidebar button lists all five. An iPad can show the app in two windows: the terminal appears in one, and the other shows a bar to bring it over. A hardware keyboard works in the terminal, Ctrl keys included.
New in 1.14: with an external display or video glasses connected (glasses mode), the phone shows a trackpad that moves a mouse pointer on the external display, and a connected Bluetooth mouse can drive it through Mouse Mode. Both need an external display to try and can be skipped. The AI Assistant gains Google (Gemini) as a bring-your-own-key provider. Ctrl and Meta from a hardware keyboard now work while a non-Latin input source is active, and an automatic reconnect returns to a tmux session on any tmux socket.
New in 1.13: a host can run its session over mosh, so it survives a network change or the phone sleeping. To try it: in Connections, swipe left on the demo host (or long-press it) and tap Edit, turn on Use Mosh, Save, and tap the host. The app logs in over SSH, starts mosh-server (installed on the demo host, with UDP ports 60000-61000 open) and carries on over UDP. UDP Ports, under Use Mosh, limits mosh to the ports a firewall opens; leave it empty for the demo host. The AI Assistant gains a Self-Hosted provider for a model the user runs on their own computer with Ollama or llama.cpp, at an address they enter. It needs no API key and sends nothing to Pockterm or any third party.

The AI Assistant (Settings, AI Assistant) is optional, requires the reviewer's own provider API key or a self-hosted model, and can be skipped for review.

Notes on guidelines:
- The app executes commands only on the user's own remote servers over SSH. It does not download or execute code that changes the app itself (2.5.2).
- No account system, so no in-app account deletion is required (5.1.1(v)); users can delete all stored hosts, keys and credentials in-app and by removing the app.
- The AI Assistant transmits terminal output to a user-configured, user-authenticated third-party provider; this is disclosed in-app before sending and in the privacy policy (5.1.2).
- The source code is public under the Apache 2.0 licence: https://github.com/jhancock1975/pockterm

(Demo host is a throwaway AWS t4g.nano running Ubuntu with mosh; torn down after approval via
scripts/teardown-demo-host.sh. Re-provision and refresh the IP/password for each new
submission.)

> **Never commit the real host IP or password to this file.** This repository is
> public. Keep the live values in `~/Documents/Apps/pockterm/demo-host.txt` and paste
> them straight into the App Store Connect review-notes field, substituting for the
> placeholders above. A password that reaches a public repo is burned even after the
> host is torn down, because the commit stays in history.

## ACTION ITEMS you must complete before submitting
1. Stand up a throwaway demo SSH host for each submission (t4g.nano, us-east-1), record the
   IP and password in `~/Documents/Apps/pockterm/demo-host.txt` (NOT here), and paste the
   review notes into App Store Connect. Tear down after approval.
2. ~~Host the privacy policy~~ DONE → https://pockterm.com/privacy.html (moved off GitHub Pages when the repo went private; the old URL 404s).
3. ~~Answer export compliance~~ DONE → `ITSAppUsesNonExemptEncryption = NO`; build 2 reports `usesNonExemptEncryption: false` (auto-cleared).
4. ~~Capture screenshots~~ DONE for 1.1 → 4 × 6.9" iPhone (1320×2868) uploaded. From 1.15 the app is iPhone and iPad (TARGETED_DEVICE_FAMILY = 1,2): 4 × 13" iPad (2064×2752) per locale, made with .claude/skills/verify/capture-store-shots.py.
