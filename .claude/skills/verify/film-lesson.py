#!/usr/bin/env python3
"""Film the "how to SSH from your iPhone" lesson (LessonUITests) on a fresh
simulator, in two takes joined by ffmpeg.

  film-lesson.py --udid U --out DIR --user ACCOUNT

Writes /tmp/fort-pockterm/{rc,tmux.conf,home} (a shell that says
private@fort-pockterm and hides the Mac's name) and needs the verify harness
built. Use a fresh simulator (xcrun simctl create ... iPhone 17): the app must
have no hosts or keys. The two takes are normalised to 30 fps and joined by
hand: simctl recordings are variable-rate, so find each beat in the video.
While part A runs it watches the simulator pasteboard for the key the app
generated and authorizes it in ~/.ssh/authorized_keys behind a forced command;
the line is removed again at the end. ACCOUNT is the Mac login name: it is
written into the app's store between the takes so it is never typed on screen.
"""
import argparse, importlib.util, pathlib, shutil, sqlite3, subprocess, threading, time, os

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("film", HERE / "film-demo-take.py")
film = importlib.util.module_from_spec(spec); spec.loader.exec_module(film)

AK = pathlib.Path.home() / ".ssh/authorized_keys"
FLAG = pathlib.Path("/tmp/fort-pockterm/authorized.flag")
MARK = "fort-pockterm/rc"
FORCED = ('command="env HOSTNAME=fort-pockterm BASH_SILENCE_DEPRECATION_WARNING=1 bash --rcfile /tmp/fort-pockterm/rc -i",'
          'no-agent-forwarding,no-port-forwarding,no-X11-forwarding ')


RC = """export PATH=/opt/homebrew/bin:$PATH HOSTNAME=fort-pockterm
unset HISTFILE
PS1='private@fort-pockterm:~$ '
cd /tmp/fort-pockterm/home
uname() { command uname "$@" | sed -E 's/^(Darwin) [^ ]+/\\1 fort-pockterm/'; }
alias tmux='command tmux -L lesson -f /tmp/fort-pockterm/tmux.conf'
alias top='command top -n 10 -o cpu'
"""
TMUX_CONF = """set -g status-right ''
set -g status-left '[#S] '
set -g default-command "env BASH_SILENCE_DEPRECATION_WARNING=1 bash --rcfile /tmp/fort-pockterm/rc -i"
set -g set-titles off
"""


def ensure_shell_files():
    d = pathlib.Path("/tmp/fort-pockterm")
    (d / "home/projects").mkdir(parents=True, exist_ok=True)
    (d / "home/photos").mkdir(exist_ok=True)
    for f in ("notes.txt", "todo.md", "recipes.txt", "budget.csv"):
        (d / "home" / f).touch()
    (d / "rc").write_text(RC)
    (d / "tmux.conf").write_text(TMUX_CONF)
    subprocess.run(["tmux", "-L", "lesson", "kill-server"], capture_output=True)


def watch(udid, done):
    while not done.is_set():
        out = subprocess.run(["xcrun", "simctl", "pbpaste", udid], capture_output=True, text=True).stdout.strip()
        if out.startswith("ssh-ed25519 ") and "\n" not in out:
            with open(AK, "a") as f:
                f.write("\n" + FORCED + out + "\n")
            FLAG.touch()
            return
        time.sleep(0.3)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--udid", required=True); ap.add_argument("--out", required=True, type=pathlib.Path)
    ap.add_argument("--user", required=True)
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    ensure_shell_files()
    FLAG.unlink(missing_ok=True)
    shutil.copy(AK, a.out / "authorized_keys.before")
    film.prepare_simulator(a.udid, "light")
    subprocess.run(["xcrun", "simctl", "spawn", a.udid, "defaults", "write", "John-Hancock.pockterm",
                    "steadyCaret", "-bool", "YES"], capture_output=True)
    derived = pathlib.Path.home() / "Library/Developer/Xcode/DerivedData"
    try:
        for part in "AB":
            if part == "B":
                subprocess.run(["xcrun", "simctl", "terminate", a.udid, film.BUNDLE], capture_output=True)
                time.sleep(1)
                cont = subprocess.check_output(["xcrun", "simctl", "get_app_container", a.udid,
                                                film.BUNDLE, "data"]).decode().strip()
                db = sqlite3.connect(pathlib.Path(cont) / "Library/Application Support/default.store")
                n = db.execute("UPDATE ZIDENTITY SET ZUSERNAME=?", (a.user,)).rowcount
                db.commit(); db.close()
                assert n == 1, n
            done = threading.Event()
            if part == "A":
                threading.Thread(target=watch, args=(a.udid, done), daemon=True).start()
            mp4 = a.out / f"part{part}.mp4"
            rec = film.Recorder(a.udid, mp4, "internal")
            time.sleep(2)
            log = a.out / f"part{part}.log"
            try:
                run(a.udid, f"LessonUITests/testLesson{part}", log)
                time.sleep(1)
            finally:
                done.set(); rec.stop()
            lines = [l for l in log.read_text(errors="replace").splitlines() if l.startswith("BEAT|")]
            (a.out / f"part{part}.beats").write_text("\n".join(lines) + "\n")
            print(part, film.result(log.read_text(errors="replace"), f"LessonUITests/testLesson{part}"))
    finally:
        # Take the recording key out again; the file goes back byte for byte
        # when nothing else changed.
        keep = [l for l in AK.read_text().splitlines() if MARK not in l]
        before = (a.out / "authorized_keys.before").read_text()
        if [l for l in keep if l.strip()] == [l for l in before.splitlines() if l.strip()]:
            shutil.copy(a.out / "authorized_keys.before", AK)
        else:
            AK.write_text("\n".join(keep) + "\n")
        print("recording key lines left:", sum(MARK in l for l in AK.read_text().splitlines()))


def run(udid, test, log):
    p = subprocess.Popen(["xcodebuild", "test-without-building", "-project", str(film.REPO / "pockterm.xcodeproj"),
                          "-scheme", "pocktermUI", "-destination", f"platform=iOS Simulator,id={udid}",
                          f"-only-testing:pocktermUITests/{test}"],
                         stdout=open(log, "wb"), stderr=subprocess.STDOUT, cwd=film.REPO)
    t0 = time.time()
    while p.poll() is None and time.time() - t0 < 600:
        txt = pathlib.Path(log).read_bytes()
        if b"Test Suite 'Selected tests' passed" in txt or b"Test Suite 'Selected tests' failed" in txt:
            time.sleep(4); break
        time.sleep(1)
    if p.poll() is None:
        p.terminate()


if __name__ == "__main__":
    main()
