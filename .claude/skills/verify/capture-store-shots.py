#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Capture the four App Store screenshots in every store language.

  capture-store-shots.py --udid U --out DIR [--langs en,fr,...]

Runs ShotsUITests/testCapture once per language and writes
DIR/shot-<lang>-<n>-<scene>.png. Every label the test taps is read from
Localizable.xcstrings, so nothing English is hard-coded.

Before running (see SKILL.md): the harness is built for U with
-derivedDataPath build/ipad-dd; .claude/skills/verify/make-demo-repo.sh has
rebuilt /tmp/pockterm-demo; the app on U has the "mac" localhost host with its
key accepted and the demo startup snippet; and for clean status bars:
  xcrun simctl status_bar U override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
"""
import argparse
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

REPO = pathlib.Path(__file__).resolve().parents[3]
LOCALES = {"en": "en_US", "es": "es_ES", "fr": "fr_FR", "it": "it_IT", "el": "el_GR",
           "ru": "ru_RU", "uk": "uk_UA", "ar": "ar_SA", "he": "he_IL", "hi": "hi_IN",
           "ja": "ja_JP", "ko": "ko_KR", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW"}
LABELS = {"L_THEME": "Terminal Theme", "L_MINIMIZE": "Minimize",
          "L_SETTINGS": "Settings", "L_CONNECTION": "Connection"}
SCENES = ("1-live-theme-switch", "2-terminal-theme", "3-pinch-zoom-reset",
          "4-keepalive-setting")


def test_env(lang):
    cat = json.loads((REPO / "pockterm/Localizable.xcstrings").read_text())["strings"]
    env = {"SHOT_LANG": lang, "SHOT_LOCALE": LOCALES[lang]}
    for var, key in LABELS.items():
        env[var] = key if lang == "en" else \
            cat[key]["localizations"][lang]["stringUnit"]["value"]
    return {f"TEST_RUNNER_{k}": v for k, v in env.items()}


def run(udid, lang, result, log):
    env = dict(__import__("os").environ, **test_env(lang))
    shutil.rmtree(result, ignore_errors=True)
    with open(log, "wb") as out:
        p = subprocess.Popen(
            ["xcodebuild", "test-without-building", "-project", str(REPO / "pockterm.xcodeproj"),
             "-scheme", "pocktermUI", "-destination", f"platform=iOS Simulator,id={udid}",
             "-derivedDataPath", str(REPO / "build/ipad-dd"),
             "-only-testing:pocktermUITests/ShotsUITests/testCapture",
             "-resultBundlePath", str(result)],
            stdout=out, stderr=subprocess.STDOUT, env=env, cwd=REPO)
        start = time.time()
        # xcodebuild tends to hang for minutes after the suite reports.
        while p.poll() is None:
            text = pathlib.Path(log).read_bytes()
            if b"Test Suite 'Selected tests' passed" in text or \
               b"Test Suite 'Selected tests' failed" in text or time.time() - start > 600:
                time.sleep(8)
                break
            time.sleep(2)
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(10)
            except subprocess.TimeoutExpired:
                p.kill()
    return b"' passed (" in pathlib.Path(log).read_bytes()


def export(result, lang, out):
    tmp = pathlib.Path(tempfile.mkdtemp())
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                    "--output-path", str(tmp)], check=True, capture_output=True)
    got = 0
    for t in json.loads((tmp / "manifest.json").read_text()):
        for a in t["attachments"]:
            n = a.get("suggestedHumanReadableName", "")
            for scene in SCENES:
                if n.startswith(scene + "_"):
                    shutil.copy(tmp / a["exportedFileName"], out / f"shot-{lang}-{scene}.png")
                    got += 1
    shutil.rmtree(tmp)
    return got


CHINA_LANGS = {"zh-Hans"}


def china(udid, on):
    """Set or clear the app's storefrontOverride (CHN) on the simulator."""
    cmd = ["xcrun", "simctl", "spawn", udid, "defaults"]
    cmd += (["write", "John-Hancock.pockterm", "storefrontOverride", "CHN"] if on
            else ["delete", "John-Hancock.pockterm", "storefrontOverride"])
    subprocess.run(cmd, capture_output=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--udid", required=True)
    ap.add_argument("--out", required=True, type=pathlib.Path)
    ap.add_argument("--langs", default=",".join(LOCALES))
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    failed = []
    for lang in a.langs.split(","):
        ok = False
        # The Simplified Chinese listing is what China mainland sees, where the
        # app has no AI assistant (AIAvailability): shoot it that way, or the
        # terminal's AI button shows up in the China store.
        china(a.udid, lang in CHINA_LANGS)
        for attempt in (1, 2):
            t0 = time.time()
            passed = run(a.udid, lang, a.out / f"{lang}.xcresult", a.out / f"{lang}.log")
            got = export(a.out / f"{lang}.xcresult", lang, a.out) if passed else 0
            print(f"{lang}: attempt {attempt} {'passed' if passed else 'FAILED'}, "
                  f"{got}/4 shots, {time.time() - t0:.0f}s", flush=True)
            if got == 4:
                ok = True
                break
        if not ok:
            failed.append(lang)
    china(a.udid, False)
    print("FAILED:", ",".join(failed) if failed else "none", flush=True)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
