"""Check the installed identity and file associations used by existing Clipmori users."""
import plistlib
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])
with (app / "Contents/Info.plist").open("rb") as source:
    info = plistlib.load(source)

expected = {
    "CFBundleIdentifier": "com.prince.LocalPaste",
    "CFBundleExecutable": "LocalPaste",
    "CFBundleName": "Clipmori",
    "CFBundleDisplayName": "拾贴 · Clipmori",
    "LSMinimumSystemVersion": "14.0",
    "LSUIElement": True,
}
for key, value in expected.items():
    if info.get(key) != value:
        raise SystemExit(f"{key}: expected {value!r}, found {info.get(key)!r}")

types = {item["UTTypeIdentifier"]: item for item in info["UTExportedTypeDeclarations"]}
backup = types["com.clipmori.backup"]
if ("public.data" not in backup["UTTypeConformsTo"]
        or "clipmori" not in backup["UTTypeTagSpecification"]["public.filename-extension"]):
    raise SystemExit("Missing .clipmori backup file association")

executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
archs = subprocess.check_output(["xcrun", "lipo", "-archs", executable], text=True).split()
if set(archs) != {"arm64", "x86_64"}:
    raise SystemExit(f"Expected a universal release, found {archs}")
print("Release identity, backup association and universal binary verified")
