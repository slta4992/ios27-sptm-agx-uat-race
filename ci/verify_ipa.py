#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Verifies the built IPA actually ships the Arabic pack (post-build CI gate)."""
import glob, plistlib, sys, zipfile

PANEL = [
    "Requesting kernel access…", "Kernel access ready.", "Open toolbox",
    "Auto-activate on launch", "Semi-jailbreak · iOS 27.0 – 27.2.1",
]
BUNDLE = [
    "Installs an overlay window in SpringBoard that shows live battery temperature and free RAM next to the system status bar. Refresh timing is adjustable so you can trade live updates for battery life. Configure units, visible metrics, and refresh speed in the Settings tab.",
]

def main():
    paths = sorted(glob.glob("build/Penumbra-*.ipa") + glob.glob("build/Cyanide-*.ipa"))
    if not paths:
        print("verify: no IPA found under build/")
        return 1
    ipa = paths[-1]
    print("verify: inspecting %s" % ipa)
    with zipfile.ZipFile(ipa) as z:
        names = [n for n in z.namelist() if n.endswith("Localization-ar.plist")]
        if not names:
            print("verify: FAILED — Localization-ar.plist missing from the app bundle")
            return 1
        pack = plistlib.loads(z.read(names[0]))
    strings = pack.get("strings") or {}
    bad = []
    if len(strings) < 1500:
        bad.append("arabic pack has only %d entries" % len(strings))
    for s in PANEL + BUNDLE:
        if s not in strings:
            bad.append("missing arabic entry: %s…" % s[:60])
    for s in PANEL + BUNDLE:
        v = strings.get(s, "")
        if v and not any("\u0600" <= ch <= "\u06ff" for ch in v):
            bad.append("entry is not arabic: %s…" % s[:40])
    if bad:
        for b in bad:
            print("verify: FAILED — " + b)
        return 1
    print("verify: OK — %d arabic entries shipped, panel + bundle copy covered" % len(strings))
    return 0

if __name__ == "__main__":
    sys.exit(main())
