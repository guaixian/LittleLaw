#!/usr/bin/env python3
"""Generate all LittleLaw platform icons from the confirmed master image,
write them as base64 text under app/tool/icon_assets/ (GitHub App channel
is UTF-8 only; app/tool/decode_icons.dart restores binaries at build time),
and also decode them into the working tree for local verification."""
import base64, io, os
from PIL import Image, ImageDraw

import sys
if len(sys.argv) < 2:
    sys.exit("usage: generate_app_icons.py <master-image>  # 方形母版图,>=1024px")
SRC = sys.argv[1]
APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(APP, "tool/icon_assets")

master = Image.open(SRC).convert("RGB")  # 1600x1600, rounded corners baked in

def square(size):
    return master.resize((size, size), Image.LANCZOS)

def rounded(size, radius_ratio=0.225):
    im = square(size).convert("RGBA")
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * radius_ratio), fill=255)
    im.putalpha(mask)
    return im

def gradient_bg(size):
    # pink (top) -> mint (bottom), sampled from master corners
    top, bottom = (246, 205, 225), (178, 238, 226)
    im = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / max(size - 1, 1)
        im.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return im.resize((size, size))

def adaptive_fg(size):
    inner = rounded(int(size * 0.88))
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    off = (size - inner.width) // 2
    canvas.alpha_composite(inner, (off, off))
    return canvas

def png_bytes(im, quantize=True):
    b = io.BytesIO()
    if quantize:
        im2 = im.quantize(colors=256, method=Image.Quantize.FASTOCTREE) if im.mode == "RGBA" \
            else im.quantize(colors=256, method=Image.Quantize.MEDIANCUT)
        im2.save(b, "PNG", optimize=True)
    else:
        im.save(b, "PNG", optimize=True)
    return b.getvalue()

files = {}  # relpath under app/ -> bytes
# branding
files["assets/branding/littlelaw_icon_1024.png"] = png_bytes(square(1024))
files["assets/branding/littlelaw_icon_rounded_1024.png"] = png_bytes(rounded(1024))
files["assets/branding/preview.png"] = png_bytes(rounded(512))
# android
for name, legacy, adaptive in [("mdpi",48,108),("hdpi",72,162),("xhdpi",96,216),("xxhdpi",144,324),("xxxhdpi",192,432)]:
    base = f"android/app/src/main/res/mipmap-{name}"
    files[f"{base}/ic_launcher.png"] = png_bytes(rounded(legacy))
    files[f"{base}/ic_launcher_foreground.png"] = png_bytes(adaptive_fg(adaptive))
    files[f"{base}/ic_launcher_background.png"] = png_bytes(gradient_bg(adaptive))
# ios
for fname, size in {"Icon-App-20x20@1x.png":20,"Icon-App-20x20@2x.png":40,"Icon-App-20x20@3x.png":60,
                    "Icon-App-29x29@1x.png":29,"Icon-App-29x29@2x.png":58,"Icon-App-29x29@3x.png":87,
                    "Icon-App-40x40@1x.png":40,"Icon-App-40x40@2x.png":80,"Icon-App-40x40@3x.png":120,
                    "Icon-App-60x60@2x.png":120,"Icon-App-60x60@3x.png":180,"Icon-App-76x76@1x.png":76,
                    "Icon-App-76x76@2x.png":152,"Icon-App-83.5x83.5@2x.png":167,
                    "Icon-App-1024x1024@1x.png":1024}.items():
    files[f"ios/Runner/Assets.xcassets/AppIcon.appiconset/{fname}"] = png_bytes(square(size))
# macos
for size in (16,32,64,128,256,512,1024):
    files[f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png"] = png_bytes(rounded(size))
# windows ico (PNG-compressed entries)
import struct
_sizes = [16, 24, 32, 48, 64, 128, 256]
_pngs = [png_bytes(rounded(s)) for s in _sizes]
_offset = 6 + 16 * len(_sizes)
_entries, _data = b"", b""
for _s, _p in zip(_sizes, _pngs):
    _entries += struct.pack("<BBBBHHII", _s % 256, _s % 256, 0, 0, 1, 32, len(_p), _offset)
    _data += _p
    _offset += len(_p)
files["windows/runner/resources/app_icon.ico"] = struct.pack("<HHH", 0, 1, len(_sizes)) + _entries + _data
# linux
files["linux/icon.png"] = png_bytes(rounded(512))

total = 0
for rel, data in sorted(files.items()):
    total += len(data)
    b64path = os.path.join(OUT, rel + ".b64")
    os.makedirs(os.path.dirname(b64path), exist_ok=True)
    b64 = base64.b64encode(data).decode()
    with open(b64path, "w") as f:
        for i in range(0, len(b64), 100):
            f.write(b64[i:i+100] + "\n")
    # decode into working tree for verification
    target = os.path.join(APP, rel)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "wb") as f:
        f.write(data)
    print(f"{rel:80s} {len(data):7d}")
print(f"TOTAL {len(files)} files, {total} bytes binary, ~{total*4//3} bytes base64")

# master b64 (jpeg 1024) + in-app icon jpeg 512
for path, size, q in [("assets/branding/icon_master.b64", 1024, 85)]:
    b = io.BytesIO(); square(size).save(b, "JPEG", quality=q, optimize=True, progressive=True)
    b64 = base64.b64encode(b.getvalue()).decode()
    with open(os.path.join(APP, path), "w") as f:
        for i in range(0, len(b64), 100):
            f.write(b64[i:i+100] + "\n")
    print(path, len(b.getvalue()), "jpeg bytes")
b = io.BytesIO(); square(512).save(b, "JPEG", quality=82, optimize=True, progressive=True)
open("/tmp/appicon512.jpg", "wb").write(b.getvalue())
print("appIconB64 jpeg", len(b.getvalue()))
