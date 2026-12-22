#!/usr/bin/env python3
"""Capture the Mac App Store screenshots (2880x1800) in every store language.

  capture-mac-shots.py --dd DERIVED --server DIR --out DIR [--langs en,fr,...]

Takes over the Mac's screen while it runs. The harness must already be built
for Mac Catalyst into DERIVED (see SKILL.md). DIR/k is the private key and
DIR/hk.pub the host key of a throwaway sshd on port 2299 (SKILL.md).
Needs a Retina display: the window is 1280x800 points, so 2560x1600 pixels.
"""
import argparse, json, os, pathlib, shutil, subprocess, sys, tempfile, time

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import importlib
LOCALES = importlib.import_module("capture-store-shots").LOCALES
REPO = pathlib.Path(__file__).resolve().parents[3]
LABELS = {"L_KEYCHAIN": "Keychain", "L_THEME": "Terminal Theme", "L_FILES": "Browse Files", "L_DONE": "Done"}
SCENES = ("1-terminal", "2-themes", "3-files", "4-hosts", "5-keys")
FRAME = pathlib.Path(__file__).with_name("mac-shot-frame.swift")


def test_env(lang, server):
    cat = json.loads((REPO / "pockterm/Localizable.xcstrings").read_text())["strings"]
    env = {"SHOT_LANG": lang, "SHOT_LOCALE": LOCALES[lang], "DEMO_USER": os.environ["USER"],
           "DEMO_PORT": "2299", "DEMO_KEY": (server / "k").read_text(),
           "DEMO_HOSTKEY": (server / "hk.pub").read_text().split()[1]}
    for var, key in LABELS.items():
        env[var] = key if lang == "en" else cat[key]["localizations"][lang]["stringUnit"]["value"]
    return {f"TEST_RUNNER_{k}": v for k, v in env.items()}


def run(lang, a, result, log):
    shutil.rmtree(result, ignore_errors=True)
    with open(log, "wb") as out:
        try:
            subprocess.run(["xcodebuild", "test-without-building", "-project", str(REPO / "pockterm.xcodeproj"),
                            "-scheme", "pocktermUI", "-destination", "platform=macOS,variant=Mac Catalyst",
                            "-derivedDataPath", str(a.dd), "-resultBundlePath", str(result),
                            "-only-testing:pocktermUITests/MacShotsUITests"],
                           stdout=out, stderr=subprocess.STDOUT, cwd=REPO, timeout=300,
                           env=dict(os.environ, **test_env(lang, a.server)))
        except subprocess.TimeoutExpired:
            pass


def export(result, lang, out, framer):
    tmp = pathlib.Path(tempfile.mkdtemp())
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                    "--output-path", str(tmp)], capture_output=True)
    got = set()
    manifest = tmp / "manifest.json"
    for t in json.loads(manifest.read_text()) if manifest.exists() else []:
        for at in t["attachments"]:
            for scene in SCENES:
                if at.get("suggestedHumanReadableName", "").startswith(scene + "_"):
                    subprocess.run([framer, tmp / at["exportedFileName"], out / f"mac-{lang}-{scene}.png"], check=True)
                    got.add(scene)
    shutil.rmtree(tmp)
    return got


def main():
    ap = argparse.ArgumentParser()
    for name in ("--dd", "--server", "--out"):
        ap.add_argument(name, required=True, type=pathlib.Path)
    ap.add_argument("--langs", default=",".join(LOCALES))
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    framer = str(a.out / ".frame")
    subprocess.run(["swiftc", "-O", str(FRAME), "-o", framer], check=True)
    failed = []
    for lang in a.langs.split(","):
        for attempt in (1, 2):
            t0 = time.time()
            run(lang, a, a.out / f"{lang}.xcresult", a.out / f"{lang}.log")
            got = export(a.out / f"{lang}.xcresult", lang, a.out, framer)
            print(f"{lang}: attempt {attempt}, {len(got)}/{len(SCENES)} shots, {time.time() - t0:.0f}s", flush=True)
            if len(got) == len(SCENES):
                break
        else:
            failed.append(lang)
    print("FAILED:", ",".join(failed) or "none", flush=True)
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()
