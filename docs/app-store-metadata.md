# Pockterm — App Store Connect metadata (draft)

Paste these into App Store Connect. Character limits noted; tighten to taste.

## Name (max 30)
Pockterm — SSH & SFTP Client

## Subtitle (max 30)
Terminal, keys & AI assistant

## Promotional text (max 170, editable anytime without review)
New: mosh support. Sessions now survive switching networks and your phone sleeping, and the AI assistant can use a model you host yourself. Free and open source.

## Description (max 4000)
Pockterm is a native SSH and SFTP client built for iPhone. Free and open source.

CONNECT
- SSH into your servers with passwords or Ed25519/RSA keys
- Trusted host-key verification warns you if a server's key ever changes
- Multiple live sessions; minimize one and pick it back up from the tab bar
- Mosh support: sessions survive network changes and sleep

BIG SCREEN
- Plug in video glasses like VITURE, or a monitor or TV, and the terminal fills that screen
- Your phone keeps the keyboard and key bar, and shows the session's files where the terminal was
- Its own text size for the glasses, a Paste button, and PgUp/PgDn through the scrollback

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
ssh,sftp,terminal,shell,console,mosh,server,port forward,tunnel,ssh client,devops,sysadmin,ai,llm

Changed for 1.14: `mosh` and `llm` added. Keywords live on the version record, so this goes
in with the next version, and every locale gets its own (each translated set needs `mosh`
and `llm` too, still under 100 characters). Brand names (OpenAI, ChatGPT, Gemini, Claude)
stay out of the keywords: guideline 2.3.7 treats other companies' trademarks there as
keyword stuffing. They belong in the description, where they say what the app works with.

## Next release (1.14) — store changes already decided
- Keywords: the set above, in every locale.
- Description, AI ASSISTANT section, every locale: add Google (Gemini) to the
  bring-your-own-key provider list.
- What's New: the Google (Gemini) provider; Help's privacy paragraph is translated again
  (since 1.11 it showed in English in every language).
- pockterm.com: add Google to the home page's provider list, and deploy the privacy pages
  that already name Google.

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
<!-- Copied from the 1.13 submission. Apple caps this field at 4000 characters, so drop the oldest New in paragraph when adding one. -->
Pockterm is an SSH/SFTP client. To review the core functionality you need a server to connect to. A demo SSH host is standing by:

    Host: <DEMO_HOST_IP>
    Port: 22
    Username: demo
    Password: <DEMO_HOST_PASSWORD>

Steps: open the Connections tab (called Hosts before 1.12), tap +, choose New Host, enter the address, then tap New Credentials, enter the username, choose Password, enter the password and Save. Back on the host, set Credentials to the ones you just made and Save. Tap the host and accept its host key. You will get a live shell. There is no time limit on the host-key prompt; take as long as you like to read it.

New in 1.13: a host can run its session over mosh, so it survives a network change or the phone sleeping. To try it: in Connections, swipe left on the demo host (or long-press it) and tap Edit, turn on Use Mosh, Save, and tap the host. The app logs in over SSH, starts mosh-server (installed on the demo host, with UDP ports 60000-61000 open) and carries on over UDP. UDP Ports, under Use Mosh, limits mosh to the ports a firewall opens; leave it empty for the demo host. The AI Assistant gains a Self-Hosted provider for a model the user runs on their own computer with Ollama or llama.cpp, at an address they enter. It needs no API key and sends nothing to Pockterm or any third party.
New in 1.12: when a connection drops (for example, switch to Airplane Mode for a few seconds, then back), the session reconnects on its own; if the shell was inside tmux, it goes back into the same tmux session. Settings, Connection has Reconnect Automatically (on by default) and Reopen in tmux. In the Keychain tab, + now offers a Secure Enclave key: the private key is made inside the iPhone's Secure Enclave and every use asks for Face ID (this needs a device with Face ID or Touch ID; the demo host accepts the password, so no key is needed for review). The Hosts tab is renamed Connections, and a Hosts | Credentials switch at its top lists saved credentials, which can now be edited and deleted.
New in 1.11: the optional AI Assistant can use Meta (Muse) as a fifth bring-your-own-key provider, alongside Anthropic, OpenAI, OpenRouter and Hugging Face, and AI Assistant settings have a Get an API key link that opens the selected provider's key page. The key bar above the keyboard now ends with a Customize key that opens Key Bar settings (reorder, remove or add keys); Done returns to the terminal.
New in 1.10: in the Keychain tab, tap a key to open it. The key screen shows the whole public key with Copy Public Key and Share Public Key buttons, for adding it to a server's authorized_keys. Code in Arabic and Hebrew help text now reads in the right order.
New in 1.9.3: one fix. The Hide Keyboard button at the end of the key bar above the keyboard did nothing; it now puts the keyboard away. Tap the terminal to bring it back.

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
4. ~~Capture screenshots~~ DONE for 1.1 → 4 × 6.9" iPhone (1320×2868) uploaded (TARGETED_DEVICE_FAMILY is now iPhone-only = 1).
