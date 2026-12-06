#!/usr/bin/env python3
"""Builds ar.lproj and en.lproj from every L("…") in the app and App/QB/Localization/en.json.
Fails when an Arabic text has no English entry, so no Arabic ever shows in the English UI."""
import json, pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "App" / "QB"
pat = re.compile(r'\bL\("((?:[^"\\]|\\.)*)"')
keys = set()
for f in app.rglob("*.swift"):
    for m in pat.finditer(f.read_text(encoding="utf-8")):
        keys.add(m.group(1))

en = json.loads((app / "Localization" / "en.json").read_text(encoding="utf-8"))
missing = sorted(k for k in keys if k not in en or not str(en[k]).strip())
if missing:
    print("Missing English for:", *missing, sep="\n  ")
    sys.exit(1)
unused = sorted(k for k in en if k not in keys)
if unused:
    print("Note, unused English entries:", *unused, sep="\n  ")

def esc(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

info = {"ar": ("QBB2", "QBB2 يتصل بالإضافات والخوادم على شبكتك المحلية لتشغيل الفيديو.", "QBB2 يحفظ الصور اللي تختارها في الصور.",
               "QBB2 يسمع كلام الفيلم على جهازك فقط عشان يطابق الترجمة مع الكلام."),
        "en": ("QBB2", "QBB2 connects to add-ons and servers on your local network to play video.", "QBB2 saves the photos you choose to Photos.",
               "QBB2 listens to the film's speech on your phone only, to line the subtitles up with it.")}
for lang, table in (("ar", {k: k for k in keys}), ("en", {k: en[k] for k in keys})):
    d = app / "Resources" / f"{lang}.lproj"
    d.mkdir(parents=True, exist_ok=True)
    lines = [f'"{esc(k)}" = "{esc(v)}";' for k, v in sorted(table.items())]
    (d / "Localizable.strings").write_text("\n".join(lines) + "\n", encoding="utf-8")
    name, net, photos, speech = info[lang]
    (d / "InfoPlist.strings").write_text(
        f'"CFBundleDisplayName" = "{name}";\n"NSLocalNetworkUsageDescription" = "{esc(net)}";\n'
        f'"NSPhotoLibraryAddUsageDescription" = "{esc(photos)}";\n'
        f'"NSSpeechRecognitionUsageDescription" = "{esc(speech)}";\n', encoding="utf-8")

print(f"OK: {len(keys)} strings, all translated (ar + en)")
