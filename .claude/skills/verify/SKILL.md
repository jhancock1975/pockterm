---
name: verify
description: Drive pockterm end-to-end in the simulator over a real SSH connection to the Mac's own sshd — build/launch recipe, XCUITest driver, and evidence capture for verifying UI changes.
---

# Verifying pockterm in the simulator

Host-side click tools (cliclick) fail without Accessibility permission, so UI
driving is done with a **temporary XCUITest target** running inside the
simulator. Real SSH sessions use the Mac's own sshd (`localhost:22` from the
simulator = the Mac) with an app-generated key added to `~/.ssh/authorized_keys`.

## One-time simulator prep

Software keyboard must be visible for keyboard-layout bugs to reproduce:

```bash
osascript -e 'quit app "Simulator"'
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
open -a Simulator
```

## Set up the driver (temporary — revert when done)

```bash
ruby .claude/skills/verify/add_uitest_target.rb   # adds pocktermUITests target
ruby .claude/skills/verify/add_scheme.rb          # adds shared pocktermUI scheme
xcodebuild build-for-testing -project pockterm.xcodeproj -scheme pocktermUI \
  -destination 'platform=iOS Simulator,name=iPhone 17' -skipPackagePluginValidation
```

The driver tests live in `.claude/skills/verify/uitests/VerifyDriverUITests.swift`
(referenced by absolute path — no repo source changes). Phases:

1. **testPhase1GenerateKey** — generates an Ed25519 key ("verify") in the app.
   Read the full public key from the app's SwiftData store, then authorize it:
   ```bash
   CONT=$(xcrun simctl get_app_container booted John-Hancock.pockterm data)
   sqlite3 "$CONT/Library/Application Support/default.store" \
     "SELECT ZPUBLICKEYOPENSSH FROM ZSSHKEYRECORD;" >> ~/.ssh/authorized_keys
   ```
   (An entry commented `verify@pockterm` may already be present from earlier runs.)
2. **testPhase2KeyboardFix** — creates identity+host (`john@localhost:22`),
   connects, accepts the TOFU host-key alert, raises the terminal keyboard,
   opens the assistant sheet, asserts the input bar is above the keyboard,
   focused, and typeable. Idempotent: reuses host/key on reruns.
3. **testPhase3AssistantWithoutTerminalKeyboard** — probes the assistant sheet
   without the terminal keyboard up, and after dismiss/reopen.

Run:

```bash
xcodebuild test-without-building -project pockterm.xcodeproj -scheme pocktermUI \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:pocktermUITests/VerifyDriverUITests/testPhase2KeyboardFix \
  -resultBundlePath /tmp/verify.xcresult

xcrun xcresulttool export attachments --path /tmp/verify.xcresult --output-path /tmp/shots
```

Screenshots come out of the xcresult attachments (named `1-connected`,
`3-assistant-sheet`, …). App-side state can always be read from the SwiftData
sqlite store (path above): `ZHOST`, `ZIDENTITY`, `ZSSHKEYRECORD`,
`ZKNOWNHOSTRECORD`.

## Terminal-emulation checks (tmux, emacs)

`testTmuxEmacsModeLine` runs emacs inside tmux over the real SSH session and
screenshots after each redraw-heavy action. Keystrokes are sent from the **Mac**
with `tmux send-keys` (`tmux-drive.sh` beside the driver), because `C-x C-s`
does not survive XCUITest's `typeText`. Ground truth comes from the tmux server
itself:

```bash
tmux -L v capture-pane -p -t v
```

Any row where the app disagrees with that is an emulation defect. This is how
the DECLRMM/Insert-Line corruption was confirmed and then shown fixed — see the
resolved entry in `docs/backlog.md`.

For emulation bugs, prefer a **headless** harness over the simulator: SwiftTerm's
`HeadlessTerminal` + `LocalProcess` drive a real pty on the Mac, so the same
comparison runs in seconds instead of minutes, and a captured byte stream can be
replayed one byte at a time to find the exact sequence that breaks the screen.
Use the simulator only to prove the wiring in the real app.

## Auto-reconnect into tmux

`testAutoReconnectIntoTmux` drops a live session from the server side and
checks the app comes back into the same tmux shell. Never point it at the
Mac's own sshd: dropping a session there means killing `sshd-session`
processes, and one of them may be John's. Use the throwaway sshd instead:

```bash
scripts/reconnect-test-sshd start                 # port 2223, own tmux server
CONT=$(xcrun simctl get_app_container booted John-Hancock.pockterm data)
sqlite3 "$CONT/Library/Application Support/default.store" \
  "UPDATE ZHOST SET ZPORT=2223, ZTMUXATTACH=1 WHERE ZLABEL='mac';"
# the drop: once the app has written its shell pid, kill only that sshd's children
SSHD=$(cat /tmp/pockterm-reconnect-sshd/sshd.pid)
( until [ -s /tmp/pockterm-rc-pid1 ]; do sleep 1; done; sleep 2; kill -9 $(pgrep -P $SSHD) ) &
xcodebuild test-without-building ... -only-testing:pocktermUITests/VerifyDriverUITests/testAutoReconnectIntoTmux
```

It passes when the shell pid before and after the drop is the same, which
means the app re-attached rather than opening a fresh shell. Measured
2026-11-24: about 8.5 minutes, nearly all of it XCUITest idle waits. Put the
host back with `ZPORT=22, ZTMUXATTACH=NULL` afterwards. The app's key must be
in `/tmp/pockterm-reconnect-sshd/authorized_keys` (`reconnect-test-sshd
authorize`).

`testReconnectFollowsTmuxStartedByHand` is the same drop with
`ZTMUXATTACH=0`: the test types `tmux new -A -s handmade` itself, and after the
reconnect the shell must be back in `handmade`. The app finds that session by
polling every 10 s, so the drop watcher sleeps ~18 s after `pid1` appears
instead of 2.

`testReconnectFollowsTmuxOnItsOwnServer` is the same with `tmux -L handsock`:
the tracker asks every socket in `${TMUX_TMPDIR:-/tmp}/tmux-$UID`, and the
reattach types `tmux -S <socket> attach`. Passed 2026-12-08 (~11 min). Clean
up with `tmux -S /tmp/pockterm-reconnect-sshd/tmux-$(id -u)/handsock kill-server`.

`testReconnectRunsSnippetWhenTmuxSessionIsGone` covers a tmux session that's
gone by the time of the reconnect (a server reboot). Set the host's
`ZSTARTUPSNIPPET='echo x >> /tmp/pockterm-rc-snip'`, then have the watcher run
`tmux -S /tmp/pockterm-reconnect-sshd/tmux-$(id -u)/default kill-session -t =handmade`
and drop the connection half a second later. It passes when the snippet has run
twice and the new shell isn't in tmux. Put `ZSTARTUPSNIPPET=NULL` back afterwards.

`testTwoSessionsStayResponsive` opens a second session to the same host,
leaves both idle for 40 s so the tmux tracker runs in each, then types into
both by their chips. Each line writes `date +%s` to `/tmp/pockterm-two-1`…`-4`.
Measured 2026-11-25 against the 2223 sshd: all four arrived, and `sample` on
the app showed its main thread idle the whole time, so a freeze seen on the
phone with two sessions did not reproduce here. The run takes about 14
minutes, nearly all XCUITest idle waits. With Reopen in tmux on, both sessions
join the same tmux session `pockterm` and mirror each other.

`testCredentialsPane` drives Connections → Credentials: edit a username, add a
password credential, delete it by swipe and confirmation. After saving a
password iOS offers "Save Password?" for iCloud Keychain; the test taps Not
Now. It edits the `verify` key's credentials to `johnny`, so put the username
back afterwards (`UPDATE ZIDENTITY SET ZUSERNAME='john'`).

**Never run a bare `tmux kill-server` here**, even with `TMUX_TMPDIR` set.
These commands run inside John's tmux, where `$TMUX` beats `TMUX_TMPDIR`, so
the kill lands on his server. That happened on 2026-11-24. Always pass `-S`
or `-L`.

## Driving the AI assistant end to end

The agent's `run_command` path (model → tool call → `SessionToolExecutor` →
`SSHEngine.exec` → real sshd) can only be checked with a live provider. It is
worth checking, because a defect there is invisible to unit tests: a non-zero
exit used to surface as an opaque Citadel error with the output discarded
(fixed in #59).

**Pass the API key without putting it in the source or a screenshot.**
`xcodebuild` forwards its own environment variables prefixed `TEST_RUNNER_` to
the test runner with the prefix stripped. It must be **exported into
xcodebuild's environment** — passing it as a build-setting argument on the
command line does not work, and would put the key in the process arguments:

```bash
export TEST_RUNNER_OR_KEY="$(tr -d '\n' < ~/Documents/open-router-key)"
xcodebuild test-without-building ... -only-testing:.../testAgentRunCommandEndToEnd
unset TEST_RUNNER_OR_KEY
```

The test reads `ProcessInfo.processInfo.environment["OR_KEY"]` and types it into
the key field, which is a `SecureField`, so screenshots stay safe.

**Selectors that are not obvious.** SwiftUI `Picker` rows are buttons labelled
`'Provider, Anthropic'` and `'Approval, Confirm everything'`, so match with
`label BEGINSWITH`. The assistant's input is a `TextField` with
placeholder `Ask the assistant…` — `app.textViews.firstMatch` grabs the
*terminal* instead. Set Approval to **Auto-run** so no confirmation tap is
needed. `Test Connection` is disabled until a key is stored, so its enabled
state is the reliable signal that the save landed.

**Afterwards, delete the key**: drive Settings → AI Assistant → **Remove**.
That clears it from the simulator Keychain without erasing the simulator, which
would also destroy the host and SSH key the harness depends on.

## The assistant is off in China mainland

`scripts/test-china-ai` proves it: it runs `ChinaAIUITests` once with the
app's `storefrontOverride` default set to `CHN` (no AI Settings row, no
assistant text in the privacy help, no AI button on the terminal) and once
without it (all three back). A simulator has no App Store account, so
StoreKit gives no storefront; the app then falls back to the device region.

**Driving the assistant on a simulator:** make sure `storefrontOverride` is
not set (`xcrun simctl spawn <udid> defaults delete John-Hancock.pockterm
storefrontOverride`), and on a first launch allow up to 5 s for the
Settings row to appear while StoreKit is asked.

## A self-hosted model server

`testSelfHostedAssistant` switches the assistant to **Self-Hosted**, saves the
server's address (which lists its models), picks one, and asks it to run
`echo LOCAL-LLM-OK > /tmp/pockterm-local-llm` over the real SSH session. The
test passes when that file appears on the Mac. Use a second Ollama on its own
port, listening on the network, so the address goes over the LAN like a
user's would (that is the path App Transport Security and the local-network
prompt apply to):

```bash
OLLAMA_HOST=0.0.0.0:11435 ollama serve &          # stop it afterwards
export TEST_RUNNER_SELF_HOSTED_ADDRESS=$(ipconfig getifaddr en0):11435
export TEST_RUNNER_SELF_HOSTED_MODEL=qwen3:8b     # one that can call tools
xcodebuild test-without-building ... -only-testing:pocktermUITests/VerifyDriverUITests/testSelfHostedAssistant
```

The prompt starts with `/no_think` so qwen3 answers in about 15 s. The
assistant's input takes several lines, so a typed newline doesn't send:
tap **Send**.

`testGoogleProvider` needs no key: it picks Google (Gemini), saves a made-up
key, runs Test Connection against Google's real endpoint and expects the app's
"key was rejected" message (Gemini answers a bad key with HTTP 400, not 401),
then removes the key. A real Gemini key would be needed to check a full
assistant turn.

## SFTP upload and tap-to-act

`testSFTPUpload` and `testSFTPUploadReplacePhotoFailure` check the file
browser against the Mac: tapping a file or a folder's ⋯ opens its actions, a
two-file upload with a name clash settled by Keep Both, Replace, a photo from
the library, and a refused write into a read-only folder. They use the
simulator that already has the `mac` host (iPhone 17 Pro Max, iOS 26.5, at the
time of writing). Fixture:

```bash
U=<udid>; D=~/pockterm-upload-e2e
mkdir -p "$D/ro"; for i in $(seq -w 1 40); do echo "filler $i" > "$D/filler-$i.txt"; done
echo "OLD a" > "$D/zz-upload-a.txt"; echo "OLD c" > "$D/zz-upload-c.txt"; chmod 555 "$D/ro"
L=$(ls -d ~/Library/Developer/CoreSimulator/Devices/$U/data/Containers/Shared/AppGroup/*/"File Provider Storage" \
    | while read d; do plutil -extract MCMMetadataIdentifier raw "$d/../.com.apple.mobile_container_manager.metadata.plist" \
    | grep -q LocalStorage && echo "$d"; done)
for x in a b c; do echo "NEW $x" > "$L/zz-upload-$x.txt"; done   # On My iPhone
xcrun simctl addmedia $U some.png                                 # one photo in the library
```

Afterwards the Mac should hold `zz-upload-a.txt` = OLD a, `zz-upload-a 2.txt` =
NEW a, `zz-upload-b.txt` = NEW b, `zz-upload-c.txt` = NEW c, and the photo
byte-identical under its own name. Remove the fixture with `chmod 755 "$D/ro";
rm -rf "$D"`.

Picker quirks the driver already handles: the Files picker opens wherever it
was last (Recents, a folder, or Browse); it shows names **without extensions**;
the photo picker reports its thumbnails as not hittable (tap by coordinate),
and its confirm button has identifier `Add` but label `Done`. When a test fails,
`xcodebuild` tends to hang after it, so cap the run (`perl -e 'alarm 300; exec
@ARGV' xcodebuild …`). The result bundle is then lost, so print what you need
to the log rather than relying on attachments.

## Strings in another language

`LocalizedMessagesUITests.testThemeAndFontNamesAreLocalized` opens a new
host's editor in one language and checks the theme and font names. The labels
come from the catalogue on the Mac, so the same test runs in any language:

```bash
L=fr; export TEST_RUNNER_L_LANG=$L TEST_RUNNER_L_JSON=$(python3 -c "
import json; c=json.load(open('pockterm/Localizable.xcstrings'))['strings']
keys=['Connections','New Host','Label','Address','Theme','Font','Default','Light','System']
print(json.dumps({k: c[k]['localizations']['$L']['stringUnit']['value'] for k in keys}, ensure_ascii=False))")
xcodebuild test-without-building ... -only-testing:pocktermUITests/LocalizedMessagesUITests
```

`LocalizedMessagesUITests.testCaptureConnectionScreen` takes App Store
screenshot 4 (Settings → Connection, tab bar showing) in one language, with
`Settings` and `Connection` in `TEST_RUNNER_L_JSON`. Run it on the iPhone 17
Pro Max simulator (1320x2868) with `simctl status_bar … override --time 9:41`.
It finds the row inside the Settings list because the Connections tab's label
also contains "Connection" in most languages.

Messages the UI can't easily reach (a host with no credentials can't be saved,
for one) are checked in the built app instead: every `<lang>.lproj/Localizable.strings`
is a plist, so `plistlib` can confirm a key ships with the expected value.

## Glasses mode (external display)

`scripts/make-glasses-simulator --boot` creates (once) and boots "iPhone 17 Pro
(Glasses)", an iPhone simulator with a 1920x1080 external display attached from
boot, and prints its UDID. Device Hub has no external-display menu; the script
switches on the TVOut display every iPhone device type already defines. Always
boot it through the script: it restarts SpringBoard once the boot settles,
because SpringBoard can drop the external display during boot and never take
it back, and then no app gets an external scene. That looks exactly like an
app bug.

- Glasses screenshots: `xcrun simctl io <udid> screenshot --display=external out.png`.
- **iOS 27**: apps built with the iOS 27 SDK get the glasses scene only from
  the scene accessory `GlassesSceneAccessory` registers. The Info.plist entry
  only serves iOS 26 and earlier. Make an iOS 27 glasses simulator with
  `RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-0 NAME="iPhone 17 Pro
  (Glasses 27)" scripts/make-glasses-simulator --boot`. `--boot` unplugs the
  display and plugs it back in, because iOS 27 never offers a display
  attached from boot to any app. Unplug and replug mid-session with
  `xcrun simctl io <udid> screenConfig --display=2 power off` (then `on`).
- `testGlassesSceneAccessory` is the short iOS 27 check: terminal on the
  glasses under the full-screen cover, unplug (the phone takes the terminal
  back), replug, minimize (glasses idle). It prints `GLASSES_UNPLUG` and
  `GLASSES_PLUG` for the host to act on, and waits up to 120 s for each.
- `testGlassesMode` runs on that simulator. A new simulator needs phase 1 (key)
  and the key authorized first. `createHost` makes the `mac` host on first connect.
- The session's real pty size, from the Mac side:
  `ps -ax -o command | grep "sshd-session: john@"` gives `john@ttysNNN`, then
  `stty -f /dev/ttysNNN size`. Don't use "the newest /dev/ttys*": the test
  runner opens ptys of its own, which read 0 0.
- `testGlassesMode` launches with `-glassesFontSize 18`. The glasses size is
  remembered, and without that each run's Larger taps creep it toward the 32pt
  maximum (it had reached 31 by 2026-10-03), so measured sizes stop meaning
  anything.
- It writes these on the Mac for the host to check afterwards:
  `/tmp/pockterm-glasses-size` and `-size-larger` (`stty size` before and
  after three Larger taps), `-pasted` (written by a command that arrived
  through the Paste button), and `-tty-1`, `-tty-2`, `-tty-1b`. The first and
  last must match, and differ from the second: typing went back to the first
  session's shell after switching back by its chip.
- While the phone's keyboard proxy holds focus, every XCUITest action first
  waits 60 s for "app to idle". The app is idle (0% CPU); most likely the
  caret blink on the glasses keeps XCUITest from deciding so. Budget for it:
  the full test takes about an hour; cap runs with
  `perl -e 'alarm 5400; exec @ARGV' xcodebuild …`.
- Close the glasses text-size menu with a tap outside it (the far-left edge).
  It stays open between taps by design, and an open menu swallows the next
  keystrokes; a status-bar tap never reaches the app.
- Hardware keys: XCUITest's synthetic keyboard is only partly real. Arrows,
  letters and Tab reach the terminal (glasses and phone alike). `.return` and
  the `.control` modifier don't, even in plain phone mode: Ctrl-C arrives as a
  plain `c` (measured 2026-10-03). `XCUIKeyboardKey.enter` is keypad Enter,
  which sends ETX (0x03) and cancels the line. So run lines with the soft
  keyboard's `\n`, and don't read a failed Return or Ctrl as an app bug
  without the same keys on an ordinary simulator as a control.
- tmux check: start `tmux -L g new -A -s g` in the glasses session, drive it
  from the Mac with `tmux -L g send-keys`, and compare the glasses screenshot
  with `tmux -L g capture-pane -p -t g`. Measured 2026-10-03: rows identical
  at 110x30, status line on the last row.
- Unplugging mid-session works with `screenConfig ... power off` (above). Also
  test the never-plugged-in path on an ordinary simulator (`testPhase2KeyboardFix`,
  `testPhase4MinimizeAndRestore`, and `testPhoneSessionSwitching`, which
  writes `/tmp/pockterm-tab-1`, `-2` and `-1b` the same way).

## Filming the site demo video

Every language's cut of the pockterm.com video is filmed in that language,
following the English master's scenes frame for frame (the table is in
`scripts/cut-demo-take`). Masters and where they live: the
`scripts/build-demo-videos` docstring.

**Server.** Never the Mac's own sshd: that films its processes and hostname.
Use a throwaway host (`scripts/provision-demo-host.sh`) with a `.hushlogin`
and neutral files in its home (`projects/`, `logs/`, `backups/`, `photos/`,
`notes.txt`). The file-browser scene waits for `projects`. Its address and
password go in `TEST_RUNNER_DEMO_HOST` / `TEST_RUNNER_DEMO_PASSWORD`, read
from the host's notes file at run time, never from the repo.

**Simulators.** Make dedicated ones and delete them afterwards, because the
assistant's API key ends up in the phone one's Keychain:

```bash
xcrun simctl create "iPhone 17 Pro Max (Filming)" \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max \
    com.apple.CoreSimulator.SimRuntime.iOS-26-5          # 1320x2868
NAME="iPhone 17 Pro (Glasses Filming)" scripts/make-glasses-simulator --boot
```

`film-demo-take.py` sets both up before every take: 9:41 in the status bar,
the phone light and the glasses phone dark (as the English cut), keyboard
autocorrection and prediction off (or the English dictionary rewrites a French
or Spanish question as it is typed), and `MultilingualKeyboardTip` marked seen
in `com.apple.keyboard.preferences`. Without that last one the Hindi keyboard
covers the keyboard area the first time it comes up with an English "Type
both languages on the same keyboard … Continue" card.

**Once per simulator**, in English, with `TEST_RUNNER_DEMO_LABEL=demo`:
`DemoHostUITests/testReviewerLogin` makes the `demo` host with password
credentials and accepts its key. On the phone simulator also set the host's
startup snippet to `top` (`UPDATE ZHOST SET ZSTARTUPSNIPPET='top'`), insert
the assistant's settings row (`ZAISETTINGS`: provider `openRouter`, model
`openai/gpt-4o`, approval `always`; bump `Z_PRIMARYKEY.Z_MAX` for entity 1),
and store the key with `PreviewUITests/testConfigureAssistant`, passing it as
an exported `TEST_RUNNER_POCKTERM_AI_KEY`. XCUITest logs the start of typed
text, so delete that run's log and result bundle afterwards.

**Each language** (any order; the two kinds can run at the same time on the
two simulators):

```bash
F=.claude/skills/verify/film-demo-take.py
$F phone   fr --udid <phone>   --out takes/fr --derived-data <dd>
$F glasses fr --udid <glasses> --out takes/fr --derived-data <dd>
scripts/cut-demo-take takes/fr ~/Documents/Apps/pockterm/videos/base/base-fr.mp4
scripts/build-demo-videos --base-dir ~/Documents/Apps/pockterm/videos/base --lang fr
```

The phone take is about 3.5 minutes, the glasses take about 2. The cutter
refuses a take it cannot place (a hold too short, a scene it cannot find), so
re-film rather than force it. Then look at a contact sheet of every cut
(`ffmpeg -i x.mp4 -vf fps=1,scale=220:-1,tile=10x3 -frames:v 1 sheet.png`):
UI and answer in the language, captions right, nothing personal on screen.

**December 2026 re-film (post-quantum shield).** The phone take ends with a
scene that taps the green shield and holds its pop-up open, so the filming host
must run OpenSSH 9.9 or later (Ubuntu 25.10 ships 10.0; Ubuntu 24.04, which
`provision-demo-host.sh` uses, ships 9.6 and would film the grey classical
shield). Don't run the provisioning script for a filming host: it overwrites
`demo-host.txt` and `teardown-demo-host.sh`, which belong to the App Review
host. Film glasses takes with `glassesPhonePane` = `files` (the script sets it);
the phone's glasses pane now defaults to the trackpad, and the test waits for
the file listing. The cut is 1008 frames; `build-demo-videos --preview-dir`
cuts the 29.6 s App Store preview from it, and `--audio-from` keeps the
English narration when English is filmed again. Film every language on a phone
simulator whose `storefrontOverride` is `USA` (`xcrun simctl spawn <phone>
defaults write John-Hancock.pockterm storefrontOverride USA`), or the assistant
scene is missing, except zh-Hans: mainland China has no assistant, so film it
with `storefrontOverride` `CHN` (on the glasses simulator too), which hides the
small AI button in the terminal toolbar as well. `film-demo-take.py` passes
`NO_ASSISTANT=1` for zh-Hans, so `testRecordDemo` skips the scene, and its cut is
made with `scripts/cut-demo-take --no-assistant` (889 frames, 29.6 s, the files
scene keeps the themes caption). `build-demo-videos` then only shifts the
captions; it still drops the assistant scene from an older 1008-frame zh-Hans
base. The zh-Hans preview takes no PREVIEW_CUTS.

Traps measured while filming the October 2026 set:
- `simctl io recordVideo` starts its video at the first screen change, and
  its timestamps can jump back by seconds mid-take while the frames stay in
  order (a 6 s jump in one take, with the other simulator busy). Cut by
  what is on screen, never by the clock; `cut-demo-take` re-times first.
- `ffmpeg -ss` before `-i` lands on the wrong frames in those files. Select
  by timestamp instead (`-vf "select='gte(t,12)'"`).
- In glasses mode `typeText` waits a minute for idle before typing and
  another after, even with quiescence waiting switched off, which is why the
  glasses test types its one line once.
- After a pinch the terminal shows reflowed old rows until `top` redraws,
  8-10 s later, so the test holds 16 s after it.
- The app's `-AppleLanguages` also picks the keyboard (Spanish with ñ,
  Japanese kana, …). `typeText` still delivers plain ASCII through all of
  them, so the glasses command line arrives intact.
- `top` can take seconds to start after `ls` on a small instance; the cutter
  leaves out the still screen in between.

## Mosh

Needs `brew install mosh` on the Mac. Two checks:

- **Protocol, against the real server**: `scripts/mosh-interop/run.sh`. No
  simulator; it compares our screen with `tmux capture-pane` under simulated
  loss and a socket swap, and checks no `mosh-server` is left after `exit` or
  a client shutdown.
- **In the app**: set `UPDATE ZHOST SET ZUSEMOSH=1 WHERE ZLABEL='mac'` (launch
  the new build once first so the column exists), then run
  `testMoshSession`. It proves the shell's parent is `mosh-server`, that the
  server got the idle timeout (`MOSH>>> tmout=345600` for the 96 h default) and writes the server's arguments to `/tmp/pockterm-mosh-args` (set `ZMOSHPORTS='60100:60105'` too and it must end in `-p 60100:60105`), screenshots
  the echo (SwiftTerm's text isn't in the accessibility tree, so the
  screenshot is the evidence), ends one session with `exit` and another with
  Close Session. Afterwards `pgrep -fl mosh-server` on the Mac must print
  nothing. A run that fails midway leaves a server behind; kill it with
  `pkill -f "^/opt/homebrew/bin/mosh-server new -s"`.
- `testTmuxStatusLineWithKeyboard` runs tmux (`-L mt`) over the host's
  session, mosh or SSH, and screenshots it with the keyboard up, hidden and
  back. Compare the top rows with `tmux -L mt capture-pane -p -t mt`. On
  2026-11-28 it caught a stray first line under mosh: SwiftTerm draws the
  scrollback line above the top row into the sliver of view left over, and
  under mosh that line is junk, so the app turns scrollback off for mosh.
  Each run relaunches the app, which leaves that run's mosh-server behind
  (it quits after the host's idle timeout).
- `testMoshSettingsAndHelp` screenshots the host editor's Mosh section and the
  Mosh help page in any language: set `TEST_RUNNER_L_LANG`, plus
  `TEST_RUNNER_L_EDIT` and `TEST_RUNNER_L_HELP` to that language's "Edit" and
  "Help" from the catalogue. It prints the picker label and the help links.

## Before submitting: log in to the App Review demo host

`DemoHostUITests.testReviewerLogin` does what a reviewer does after
`scripts/provision-demo-host.sh`: new host, new password credentials, connect,
accept the host key, hold the session. The credentials come from the
environment, never from a file in the repo:

```bash
export TEST_RUNNER_DEMO_HOST=$(grep -m1 'Host:' ~/Documents/Apps/pockterm/demo-host.txt | awk '{print $2}')
export TEST_RUNNER_DEMO_PASSWORD=$(grep -m1 'Password:' ~/Documents/Apps/pockterm/demo-host.txt | awk '{print $2}')
xcodebuild test-without-building -project pockterm.xcodeproj -scheme pocktermUI \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:pocktermUITests/DemoHostUITests/testReviewerLogin
```

It prints `HOLDING>>>` once connected and holds for 25 s. Run `who` on the demo
host in that window: the app's session is the one on a `pts`. A plain
`ssh demo@host cmd` gets no pts, so it can't be mistaken for the app.

**Don't check the host's password login with `expect` on this Mac.** It hangs
after sending the password, right or wrong, and looks exactly like a broken
host. Use `SSH_ASKPASS` with `SSH_ASKPASS_REQUIRE=force` and a script that
prints the password. It answers in about 4 s.

## Mosh going silent, and typing inside tmux on the glasses

`testMoshSurvivesASilentServer` needs a host with Use Mosh on. Once the app
writes `/tmp/pockterm-mosh-ppid` (the session's mosh-server pid), the host
freezes that one process for 12 s and lets it go:

```bash
P=$(cat /tmp/pockterm-mosh-ppid); kill -STOP $P; sleep 12; kill -CONT $P
```

Never touch any other mosh-server: John's own sessions run on this Mac. The
client opens a fresh socket after about 7 s of silence, and typing after the
pause has to reach the shell (`/tmp/pockterm-mosh-after`) and show on screen.

`testGlassesTypingInsideTmux` starts `tmux -L g66` from the phone keyboard in
glasses mode and types a line inside it; the host checks
`/tmp/pockterm-g66-before` and `-after`, then runs `tmux -L g66 kill-server`.

## Trackpad in glasses mode (#65)

`testGlassesTrackpad` (glasses simulator, ~10 min) runs a raw-mode `cat` with
SGR mouse reporting on and checks the bytes a tap, a two-finger tap, the Click
button and touch-hold-drag produce (`/tmp/pockterm-trackpad-events`), then
starts `tmux -L tp` with mouse on and two panes and checks a click on the right
half selects pane 1. Afterwards: `tmux -L tp kill-server`. XCUITest has no
two-finger pan, so scrolling is covered by unit tests only. Don't `pkill -f`
anything matching the background command's own text: it kills the wrapper.

`testGlassesTrackpadMenu` (~4 min) checks the two-finger menu (no Copy with
nothing selected; Select All, Copy), tap-then-drag selecting (launched with
`-trackpadTapDragWindow 4`, since XCUITest can't tap and drag half a second
apart) and Paste reaching a waiting `read` (`/tmp/pockterm-trackpad-paste`).
Keep the pasted lines short: macOS caps a tty input line at 1024 bytes.

`testGlassesMouseMode` (~9 min) launches with `-fakeMouseConnected YES` (the
sim has no GCMouse): the trackpad's Use Mouse banner, Mouse Mode coming up,
typing reaching the shell through Mouse Mode's own keyboard proxy, and Use
Trackpad going back. Never pass `-glassesBluetoothMouse` as a launch argument:
the argument domain overrides the app's own writes, so Use Mouse silently does
nothing. The sim reports no pointer lock (no pointer), so the lock itself is
only observable on a device, in Mouse Mode's status line.

`testGlassesMouseModeClicks` (~13 min) is the Bluetooth mouse as an iPhone
delivers it. With `-fakeMousePointer YES` (Debug builds), each tap off Use
Trackpad first hovers there, the way AssistiveTouch's pointer does before its
click arrives as a touch. A raw `cat` with SGR mouse reporting must record a
press and release at 1;1, the middle, and the last column and row (`stty
size`). Tap the phone's window (`windows.containing` the Use Trackpad button;
the first window is the glasses'), and keep taps out of the bottom 34 pt:
iOS keeps touches there for the home gesture.

The keyboard drawn on the glasses (`testGlassesScreenKeyboard*` in
`GlassesKeyBarUITests`, run by `scripts/test-glasses`): the tests can't see the
glasses, so in Debug builds Mouse Mode (and the trackpad pane) carry a
`glasses-kb-state` / `glasses-screen-kb-state` text saying "kb up" or "kb
down", and Mouse Mode's carries as its value a JSON map of every key to the
phone position that clicks it. `-fakeHardwareKeyboard YES|NO` overrides
GCKeyboard (the sim may report a keyboard); the Mouse Mode tests that expect
the phone's keyboard pass YES. While the glasses' keyboard is up, `-fakeMousePointer`
stops exempting the Show Keyboard and Use Trackpad buttons, so every point on
the phone is a place on the glasses.

`testGlassesQuickReplug` replugs the glasses display (`screenConfig ... power
off`, a short gap, `on`) at each checkpoint, which is what coming back from
the background does on a device. Before the container handoff in
`TerminalHostContainer` the glasses went black every time. The host runs the
replug; `testGlassesBackgroundAndReturn` presses Home instead, which the
simulator survives even without the fix.

`testGlassesCtrlMetaUnderInputSources` sends Ctrl-C and Option-x as hardware
keys into a raw `cat > /tmp/pockterm-keys` (expect `03 1b 78`). The sim does
not switch input source on Ctrl-Space (it reaches the shell as `00`), so the
Zhuyin case itself is covered by unit tests only, and XCUITest hung on the
Option key after that: stop the run by hand if it goes past ~5 minutes.

## Gotchas

- **Each UI action can stall ~60s**: XCUITest waits for app quiescence and the
  connecting spinner / terminal caret animate forever. A phase-2 run takes
  ~4-5 min. Budget for it; don't kill the run.
- **First TOFU accept is slow** — slow enough that sshd's LoginGraceTime can
  drop the handshake (`NIOCore.ChannelError error 0`, connection failed). The
  accepted key is still stored; **just rerun** — the second attempt skips the
  alert and connects fast.
- **XCUIElement `app.keyboards` frame lies**: it excludes the predictive bar
  (~45pt). Don't assert "field above keyboard frame" — assert `isHittable`,
  which correctly detects predictive-bar coverage, and eyeball the screenshot.
- SwiftUI's automatic keyboard avoidance has the same defect (frame without
  the predictive bar) — that's why AssistantView and TerminalHostView do
  manual avoidance.
- `defaults read com.apple.iphonesimulator` + accessibility snapshots make
  `log show` noisy; app-side debugging is easiest via `NSLog("POCKVERIFY …")`
  and `xcrun simctl spawn booted log show --last 5m --predicate
  'eventMessage CONTAINS "POCKVERIFY"'`.

## Cleanup

```bash
.claude/skills/verify/cleanup.sh
```

**Do not hand-roll this with git.** `Package.resolved` is tracked *inside* the
bundle, at
`pockterm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`,
so `git checkout -- pockterm.xcodeproj` silently reverts any dependency re-pin
along with the harness target, leaving no diff to notice afterwards. The script
restores `project.pbxproj` from the snapshot `add_uitest_target.rb` takes,
deletes only the `pocktermUI` scheme, and then fails loudly if `Package.resolved`
moved or the harness target survived.

Clean up **before** running anything against the `pockterm` scheme. That scheme
is autocreated, not shared, and it disappears from `xcodebuild -list` while the
harness target is in the project — `scripts/test.sh` then fails with
`does not contain a scheme named "pockterm"`, which looks like a broken repo
and is only the harness still being installed.

Optionally remove the `verify@pockterm` line from `~/.ssh/authorized_keys` if
the simulator app's key should no longer be able to SSH into the Mac.

## Steady caret: do this first on any simulator

```bash
xcrun simctl spawn <udid> defaults write John-Hancock.pockterm steadyCaret -bool YES
```

A blinking caret is a UIKit animation that repeats forever, so XCUITest never
sees the app go idle and waits its full 60 s before every action. With
`steadyCaret` the caret holds still (`CaretBlink` in CaretLiveness.swift):
the #66 tmux test went from 261 s to 21 s. Glasses tests: `scripts/test-glasses`.

## iPad

- Build the harness with `TARGETED_DEVICE_FAMILY=1,2` on the xcodebuild line
  and pass the iPad's UDID (`name=` is ambiguous once two sims are booted).
  The iPad Pro 13-inch (M5) simulator captures at 2064x2752, the App Store's
  13-inch iPad size.
- Tabs: call `app.openTab("Settings")` (uitests/TabNav.swift), never
  `app.tabBars`. iPad has no UITabBar: tabs are buttons in a floating top bar,
  later ones sit behind "Next Page", and `ToggleSideBar` opens the full list.
- Form sheets leave the screen behind them hittable on iPad, and a tap there
  dismisses the sheet. Queries must not match labels from the list behind.
- `IPadWindowsUITests` opens a second window from the Home Screen icon's
  "New Window" menu and checks only one window shows the terminal.
- Hardware keyboard: `ConnectHardwareKeyboard` only applies while Device Hub
  (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`) is running.
  Without it, `typeKey(.., modifierFlags: .control)` arrives as a plain letter:
  a harness artifact, not an app bug.
- Every XCUITest action waits up to 60 s for an idle app; the caret never
  idles and `_setUsesQuiescenceWaiting:` no longer works in Xcode 27. Send a
  whole command per `typeText`, not per key.

## Store screenshots

`/tmp/pockterm-demo` (the "aurora" repo the shots `cd` into) is wiped on
reboot: run `make-demo-repo.sh` before capturing.

## Mac (Catalyst): UI tests and store screenshots

**Start with `scripts/test-mac`.** It runs `MacFilesUITests` and
`MacEnclaveUITests` with no one there: waits until the Mac is unlocked and idle,
keeps it awake only while testing, starts its own servers, and stops and retries
if someone comes back. What follows is for running a single test by hand.

These take over the Mac's screen, mouse and keyboard while they run. Ask first,
and stop when asked.

The screen must be unlocked, for the clicks and for the Keychain (a locked Mac
gives errSecInteractionNotAllowed, -25308). Run them under `caffeinate -di
<command>`: it keeps the Mac from locking and stops by itself with the command.

```bash
DD=<derived data dir>; F=(-project pockterm.xcodeproj -scheme pocktermUI -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath $DD)
xcodebuild build-for-testing "${F[@]}" -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates
xcodebuild test-without-building "${F[@]}" -only-testing:pocktermUITests/MacFilesUITests/testSFTPOff
```

Screenshots: `capture-mac-shots.py --dd $DD --server DIR --out OUT`, about 50 s
a language. The app runs with `-demoData YES` (`DemoData.swift`, debug builds
only): made-up hosts and keys, in memory, so nothing stored on the Mac shows.
DIR holds a throwaway sshd on 127.0.0.1:2299 (Homebrew OpenSSH, so the shield is
green): host key `hk`, client key `k`, and in its config

```
SetEnv ZDOTDIR=DIR/rc                          # rc/.zshrc: demo prompt and commands
Subsystem sftp internal-sftp -d /tmp/aurora    # make-demo-repo.sh, moved there
PrintLastLog no
```

Secure Enclave keys: `MacEnclaveUITests`, with that same server. Touch ID is
faked by `-fakeBiometry accept,cancel` (`Biometry.swift`, debug builds only):
one answer per prompt, the last repeats; also `unavailable` and `changed`. The
key and signatures are the Mac's real enclave. The test leaves the public key
on the clipboard, so while it runs, poll `pbpaste` and write the
`ecdsa-sha2-nistp256 ... touch@pockterm` line to the server's authorized_keys.
Give sshd absolute paths for `-f` and `-E`, or it resets every connection.
Never ask anyone to touch the sensor.

Arabic and Hebrew need the right-to-left launch flags as well as
`-AppleLanguages`, or the text is translated but nothing is mirrored.

## Post-quantum key exchange

`PostQuantumUITests` covers the badge, the badge's pop-up, the Settings audit and
Require Post-quantum. The Mac's sshd (OpenSSH 10) negotiates
`mlkem768x25519-sha256`; the classical cases need a throwaway sshd limited to
`KexAlgorithms curve25519-sha256`:

```bash
scripts/pq-test-sshd start      # 127.0.0.1:2297, current user, own host key
# ... run -only-testing:pocktermUITests/PostQuantumUITests ...
scripts/pq-test-sshd stop       # kills only the pid it wrote
```

The tests add their own hosts (`pqmac`, `pqclassic`, `pqstrict`,
`pqstrictmac`) using the existing `john` credentials, and leave them behind.
