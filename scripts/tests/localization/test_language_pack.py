#!/usr/bin/env python3
"""Source-contract checks for the runtime language packs.

After the localisation trim the app offers exactly two languages: English
(identity strings in code) and Simplified Chinese, shipped as
Cyanide/Localization-zh-Hans.plist. The picker list, the bundled pack files
and Info.plist's CFBundleLocalizations must agree. The old machine-translated
packs (de, fr, es, it, ja, ko, pl, pt-BR, ru, th, tr, vi, ar) are gone and
must not be listed again without a pack to load.
"""
import json
import pathlib
import plistlib
import re
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[3]
INFO = ROOT / "Cyanide/Info.plist"
IMPL = ROOT / "Cyanide/Localization/CyanideLanguage.m"

IDENTITY = "en"
PACKS = {
    "zh-Hans": ROOT / "Cyanide/Localization-zh-Hans.plist",
}
REMOVED_CODES = ["de", "fr", "es", "it", "ja", "ko", "pl", "pt-BR",
                 "ru", "th", "tr", "vi", "ar"]
REQUIRED = [
    "Home", "Packages", "Sources", "Log", "Settings", "Language",
    "Follow System", "Cancel", "OK", "Install", "File Browser",
    "Process Viewer", "Kernel access is not active. Run the chain first.",
    "Checking for Updates…", "Update Available", "Clear Queue?", "Favorites",
    "CarPlay without Siri", "Turning On Location Services",
    "Turning Off Location Services", "Location Services On", "Location Services Off",
]

# The bundled runtime packs must be exactly the ones the picker advertises.
pack_files = sorted(p.name for p in (ROOT / "Cyanide").glob("Localization-*.plist"))
assert pack_files == sorted(f"Localization-{code}.plist" for code in PACKS), (
    f"unexpected bundled runtime packs: {pack_files}"
)

catalogs = {}
pattern_sets = {}
for code, pack_path in PACKS.items():
    data = plistlib.loads(pack_path.read_bytes())
    strings = data.get("strings")
    patterns = data.get("patterns")
    assert isinstance(strings, dict) and strings, f"{code}: strings missing"
    assert isinstance(patterns, list) and patterns, f"{code}: patterns missing"

    for key, value in strings.items():
        assert isinstance(key, str) and key.strip(), f"{code}: bad key {key!r}"
        assert isinstance(value, str) and value.strip(), f"{code}: empty value for {key!r}"

    missing = [k for k in REQUIRED if k not in strings]
    assert not missing, f"{code}: missing translations {missing}"
    xml_keys = ET.fromstring(pack_path.read_bytes()).findall("./dict/dict/key")
    assert len(xml_keys) == len(strings), f"{code}: duplicate string key"
    catalogs[code] = set(strings)

    compiled = []
    for item in patterns:
        pattern = item.get("pattern")
        template = item.get("template")
        assert isinstance(pattern, str) and pattern, f"{code}: bad pattern"
        assert isinstance(template, str) and template, f"{code}: bad template"
        regex = re.compile(pattern)
        references = set(map(int, re.findall(r"\$(\d+)", template)))
        assert references == set(range(1, regex.groups + 1)), (
            f"{code}: capture mismatch for {pattern!r}: {template!r}"
        )
        compiled.append(regex.pattern)
    assert len(compiled) == len(set(compiled)), f"{code}: duplicate pattern"
    pattern_sets[code] = compiled

impl = IMPL.read_text(encoding="utf-8")
for symbol in ("CyanideLanguageInstall", "CyanideLocalized",
               "cy_language_setText:", "cy_language_setTitle:",
               "CyanideStringMatchesEnglish", "CyanideLanguageSupportedCodes"):
    assert symbol in impl, f"localization implementation missing {symbol}"

# The picker list is exactly English (identity) + Simplified Chinese.
supported = re.search(
    r"NSArray<NSString \*> \*CyanideLanguageSupportedCodes\(void\)\s*\{\s*return @\[(.*?)\];",
    impl,
    re.S,
)
assert supported, "CyanideLanguageSupportedCodes implementation not found"
listed = [item.strip() for item in supported.group(1).split(",") if item.strip()]
assert listed == ["CyanideLanguageEnglish", "CyanideLanguageSimplifiedChinese"], (
    f"language list changed: {listed}"
)
native = re.search(r"NSString \*CyanideLanguageNativeName\(NSString \*code\)\s*\{(.*?)\n\}", impl, re.S)
assert native, "CyanideLanguageNativeName implementation not found"
for code in REMOVED_CODES:
    for region in (supported.group(0), native.group(0)):
        assert f'"{code}"' not in region, (
            f"{code!r} is still registered in CyanideLanguage.m without a bundled pack"
        )

# System language follows zh* -> Simplified Chinese, everything else -> English.
system = re.search(r"NSString \*CyanideLanguageSystemCode\(void\)\s*\{(.*?)\n\}", impl, re.S)
assert system, "CyanideLanguageSystemCode implementation not found"
assert 'hasPrefix:@"zh"' in system.group(1), "zh system languages are not detected"
assert "CyanideLanguageSimplifiedChinese" in system.group(1)
assert "CyanideLanguageEnglish" in system.group(1)

info = plistlib.loads(INFO.read_bytes())
localizations = info.get("CFBundleLocalizations") or []
assert set(localizations) == {IDENTITY, *PACKS}, (
    f"Info.plist localizations {localizations} do not match the bundled languages"
)

permission_keys = {key for key in info if key.endswith("UsageDescription")}
for code in PACKS:
    permission_path = ROOT / f"Cyanide/{code}.lproj/InfoPlist.strings"
    permission_copy = permission_path.read_text(encoding="utf-8")
    translated_keys = re.findall(r'^"([^"]+)"\s*=\s*"\S', permission_copy, re.MULTILINE)
    assert sorted(translated_keys) == sorted(permission_keys), f"{code}: permission copy differs"

# The Control Center / Shortcuts catalog: English source plus a complete
# Simplified Chinese translation. Other languages are no longer offered.
controls = json.loads((ROOT / "CyanideControls/Localizable.xcstrings").read_text(encoding="utf-8"))
assert controls["sourceLanguage"] == IDENTITY
assert controls["strings"], "Control Center and Shortcuts catalog is empty"
for key, item in controls["strings"].items():
    for code in PACKS:
        assert code in item.get("localizations", {}), f"Controls: missing {code} for {key!r}"
        unit = item["localizations"][code]["stringUnit"]
        assert unit["state"] == "translated" and unit["value"].strip(), f"Controls: {code} {key!r}"

for code, pack_path in PACKS.items():
    data = plistlib.loads(pack_path.read_bytes())
    print(f"{code}: {len(data['strings'])} strings, {len(data['patterns'])} patterns")
print(f"languages: {IDENTITY} (identity) + {', '.join(PACKS)}; packs ok")
