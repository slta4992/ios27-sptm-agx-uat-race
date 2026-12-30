#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Arabic localization guard — runs before the IPA build.

Fails when any user-facing English copy has no Arabic entry in
Cyanide/Localization-ar.plist. Scope = the same edge the runtime translates:

  1. UIKit text: setText: / setTitle:(forState:) / placeholder / alerts /
     action titles / initWithTitle:
  2. CyanideLocalized("…") and PenumbraL10n.t("…") call sites
  3. SwiftUI Text("…")
  4. Bundle metadata (name / description / compatibility note / warning) from
     the built-in catalogs and from the remote bundle feed when reachable

Every gap prints as  path:line: [kind] untranslated: "…"
Exit 0 = clean, 1 = gaps.
"""
import argparse, json, os, plistlib, re, sys, urllib.request

ROOT = os.path.dirname(os.path.abspath(os.path.dirname(__file__)))
SRC = os.path.join(ROOT, "Cyanide")
PACK = os.path.join(SRC, "Localization-ar.plist")
EXEMPT_FILE = os.path.join(ROOT, "ci", "localization_exempt.txt")
SKIP_DIRS = {"Assets.xcassets", "experimental"}

# one ObjC literal group: @"a" "b" @"c"   (adjacent literals concatenate)
OBJC_LIT = r'@"(?:[^"\\]|\\.)*"(?:\s*(?:@)?"(?:[^"\\]|\\.)*")*'
SWIFT_LIT = r'"(?:[^"\\]|\\.)*"'

OBJC_RULES = [
    ("label",       re.compile(r'setText:\s*(' + OBJC_LIT + r')')),
    ("button",      re.compile(r'setTitle:\s*(' + OBJC_LIT + r')')),
    ("alert",       re.compile(r'alertControllerWithTitle:\s*(' + OBJC_LIT + r')')),
    ("alert-msg",   re.compile(r'message:\s*(' + OBJC_LIT + r')')),
    ("action",      re.compile(r'actionWithTitle:\s*(' + OBJC_LIT + r')')),
    ("title",       re.compile(r'initWithTitle:\s*(' + OBJC_LIT + r')')),
    ("placeholder", re.compile(r'setPlaceholder:\s*(' + OBJC_LIT + r')')),
    ("l10n",        re.compile(r'CyanideLocalized\(\s*(' + OBJC_LIT + r')')),
    ("l10n",        re.compile(r'NSLocalizedString\(\s*(' + OBJC_LIT + r')')),
    ("label",       re.compile(r'\.text\s*=\s*(' + OBJC_LIT + r')')),
    ("title",       re.compile(r'\.title\s*=\s*(' + OBJC_LIT + r')')),
    ("bundle",      re.compile(r'@"(?:name|description|summary|compatibilityNote|unsupportedMessage|warning|detail)"\s*:\s*(' + OBJC_LIT + r')')),
    ("bundle",      re.compile(r'\b(?:name|shortDescription|longDescription|subtitle|summary|unstableWarning|installDisabledReason|compatibilityNote)\s*:\s*(' + OBJC_LIT + r')')),
    ("bundle",      re.compile(r'\.(?:unstableWarning|installDisabledReason|shortDescription|summary)\s*=\s*(' + OBJC_LIT + r')')),
]
SWIFT_RULES = [
    ("l10n",  re.compile(r'PenumbraL10n\.t\(\s*(' + SWIFT_LIT + r')')),
    ("view",  re.compile(r'Text\(\s*(' + SWIFT_LIT + r')')),
    ("label", re.compile(r'\.text\s*=\s*(' + SWIFT_LIT + r')')),
    ("title", re.compile(r'\.title\s*=\s*(' + SWIFT_LIT + r')')),
]

def unescape(group):
    parts = re.findall(r'@?"((?:[^"\\]|\\.)*)"', group)
    text = "".join(parts)
    text = text.replace("\\n", " ").replace("\\t", " ").replace('\\"', '"').replace("\\\\", "\\")
    return re.sub(r"\s+", " ", text).strip()

def is_technical(t):
    if not t or len(t) < 2:
        return True
    if not re.search(r"[A-Za-z]", t):
        return True
    if not re.search(r"[A-Za-z]{2}", t):
        return True
    if not re.search(r"\s", t):
        return True                                  # identifiers, values, keys
    if re.match(r"^(https?://|/|~/|file://|@executable_path)", t):
        return True
    if re.match(r"^[A-Za-z0-9_.\-]+(\.[A-Za-z0-9_.\-]+)+$", t):
        return True
    if re.fullmatch(r"[A-Z0-9_ .:\-]+", t):
        return True                                  # ALL_CAPS keys
    if len(re.sub(r"%@|%ld|%lu|%d|%u|%s|%\.\df|%f|[-–—·:()\[\]{}\s]", "", t)) < 4:
        return True
    return False

def load_exempt():
    if not os.path.exists(EXEMPT_FILE):
        return set()
    return {l.strip() for l in open(EXEMPT_FILE, encoding="utf-8")
            if l.strip() and not l.startswith("#")}

def load_pack():
    if not os.path.exists(PACK):
        sys.exit("guard: arabic pack missing: " + PACK)
    pack = plistlib.load(open(PACK, "rb"))
    patterns = []
    for item in pack.get("patterns") or []:
        try:
            patterns.append(re.compile(item["pattern"]))
        except re.error:
            pass
    return pack.get("strings") or {}, patterns

def scan():
    for base, dirs, files in os.walk(SRC):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for name in sorted(files):
            if not name.endswith((".m", ".swift")):
                continue
            path = os.path.join(base, name)
            data = open(path, encoding="utf-8", errors="replace").read()
            rules = SWIFT_RULES if name.endswith(".swift") else OBJC_RULES
            for kind, rx in rules:
                for m in rx.finditer(data):
                    raw = m.group(1)
                    text = unescape(raw) if name.endswith((".m", ".swift")) else raw
                    line = data.count("\n", 0, m.start(1)) + 1
                    yield os.path.relpath(path, ROOT), line, kind, text

FEED_URLS = ["https://raw.githubusercontent.com/MinePlayer16/MinePlayer16.github.io/refs/heads/main/repotweaks.json"]

def feed_hits(timeout=20):
    for url in FEED_URLS:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "penumbra-ci"})
            feed = json.loads(urllib.request.urlopen(req, timeout=timeout).read().decode("utf-8"))
        except Exception as exc:
            print("guard: remote bundle feed unreachable — remote check skipped (%s)" % type(exc).__name__)
            continue
        for tw in feed.get("tweaks") or []:
            for key in ("name", "description", "compatibilityNote", "unsupportedMessage"):
                val = tw.get(key)
                if isinstance(val, str) and val.strip():
                    yield url, 0, "feed:" + key, val.strip()

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--report", action="store_true")
    ap.add_argument("--no-feed", action="store_true")
    args = ap.parse_args()

    strings, patterns = load_pack()
    exempt = load_exempt()
    hits = list(scan()) + ([] if args.no_feed else list(feed_hits()))

    gaps, checked, seen = [], 0, set()
    for path, line, kind, text in hits:
        if is_technical(text) or text in exempt:
            continue
        checked += 1
        if text in strings or any(rx.search(text) for rx in patterns):
            continue
        key = (path, line, text)
        if key in seen:
            continue
        seen.add(key)
        gaps.append((path, line, kind, text))

    for path, line, kind, text in gaps:
        loc = "%s:%s" % (path, line) if line else path
        print('%s: [%s] untranslated: "%s"' % (loc, kind, text[:200]))

    print("guard: %d copy strings checked, %d untranslated" % (checked, len(gaps)))
    if gaps:
        print("guard: FAILED — %d arabic entries missing from Cyanide/Localization-ar.plist" % len(gaps))
        return 1
    print("guard: OK — every user-facing string has an arabic entry")
    return 0

if __name__ == "__main__":
    sys.exit(main())
