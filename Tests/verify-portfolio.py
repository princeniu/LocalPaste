"""Validate the staged cover and both eight-frame language sequences."""
import hashlib
import struct
import sys
from pathlib import Path

root = Path(sys.argv[1])
images = [(root / "clipmori-real-ui.png", 1080, 344)]
for language in ("zh", "en"):
    for step in range(8):
        images.append((root / "demo-frames" / f"{language}-{step:02}.png", 960, 540))

digests = set()
for path, width, height in images:
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise SystemExit(f"Invalid PNG: {path.name}")
    pixels_x, pixels_y = struct.unpack(">II", data[16:24])
    if pixels_x < width or pixels_y * width != height * pixels_x:
        raise SystemExit(f"Unexpected viewport: {path.name} ({pixels_x}x{pixels_y})")
    digests.add(hashlib.sha256(data).digest())
if len(digests) != len(images):
    raise SystemExit("Expected a distinct cover and distinct bilingual demo frames")
print(f"Verified {len(images)} synthetic portfolio renders in {root}")
