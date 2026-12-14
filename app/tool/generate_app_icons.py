#!/usr/bin/env python3
"""Generate and validate every LittleLaw launcher icon with Pillow only."""

from __future__ import annotations

import argparse
import base64
import io
import json
import math
import platform
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

APP_ROOT = Path(__file__).resolve().parents[1]
BRANDING = APP_ROOT / "assets" / "branding"
ANDROID_RES = APP_ROOT / "android" / "app" / "src" / "main" / "res"
IOS_ICONS = APP_ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
MACOS_ICONS = APP_ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
WINDOWS_ICON = APP_ROOT / "windows" / "runner" / "resources" / "app_icon.ico"

MASTER_SIZE = 1024
RENDER_SCALE = 2
ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
ANDROID_ADAPTIVE = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
IOS_SIZES = {
    "Icon-App-20x20@1x.png": 20,
    "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58,
    "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40,
    "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}
MACOS_SIZES = {
    "app_icon_16.png": 16,
    "app_icon_32.png": 32,
    "app_icon_64.png": 64,
    "app_icon_128.png": 128,
    "app_icon_256.png": 256,
    "app_icon_512.png": 512,
    "app_icon_1024.png": 1024,
}
ICO_SIZES = (16, 24, 32, 48, 64, 128, 256)
RESAMPLE = Image.Resampling.LANCZOS


def build_svg() -> str:
    """Canonical editable vector; geometry mirrors the Pillow renderer below."""
    return """<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024" role="img" aria-labelledby="title desc">
  <title id="title">LittleLaw app icon</title>
  <desc id="desc">An original white geometric L combined with a balanced scale on a deep blue and cyan glass background.</desc>
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#06162E"/>
      <stop offset="0.48" stop-color="#0A4267"/>
      <stop offset="1" stop-color="#007F91"/>
    </linearGradient>
    <radialGradient id="topGlow" gradientUnits="userSpaceOnUse" cx="82" cy="51" r="799">
      <stop offset="0" stop-color="#82DCFF" stop-opacity="0.15"/>
      <stop offset="1" stop-color="#82DCFF" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="bottomGlow" gradientUnits="userSpaceOnUse" cx="973" cy="973" r="666">
      <stop offset="0" stop-color="#3CF5EB" stop-opacity="0.16"/>
      <stop offset="1" stop-color="#3CF5EB" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="glass" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.10"/>
      <stop offset="1" stop-color="#FFFFFF" stop-opacity="0.025"/>
    </linearGradient>
    <filter id="markShadow" x="-20%" y="-20%" width="140%" height="150%" color-interpolation-filters="sRGB">
      <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#001228" flood-opacity="0.22"/>
    </filter>
  </defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <rect width="1024" height="1024" fill="url(#topGlow)"/>
  <rect width="1024" height="1024" fill="url(#bottomGlow)"/>
  <rect x="144" y="144" width="736" height="736" rx="208" fill="url(#glass)" stroke="#FFFFFF" stroke-opacity="0.14" stroke-width="6"/>
  <g fill="#FFFFFF" filter="url(#markShadow)">
    <!-- The vertical stem and low right foot make the L unmistakable. -->
    <rect x="432" y="224" width="160" height="568" rx="32"/>
    <rect x="432" y="632" width="368" height="160" rx="32"/>
    <!-- A broad beam and solid pans survive 16 px rendering without hairlines. -->
    <rect x="192" y="288" width="640" height="64" rx="32"/>
    <rect x="276" y="336" width="40" height="136" rx="20"/>
    <rect x="708" y="336" width="40" height="136" rx="20"/>
    <path d="M192 448H400C392 504 360 552 296 552C232 552 200 504 192 448Z"/>
    <path d="M624 448H832C824 504 792 552 728 552C664 552 632 504 624 448Z"/>
  </g>
</svg>
"""


def gradient_color(t: float) -> tuple[int, int, int]:
    stops = (
        (0.0, (6, 22, 46)),
        (0.48, (10, 66, 103)),
        (1.0, (0, 127, 145)),
    )
    for (left_t, left), (right_t, right) in zip(stops, stops[1:]):
        if t <= right_t:
            amount = (t - left_t) / (right_t - left_t)
            return tuple(round(a + (b - a) * amount) for a, b in zip(left, right))
    return stops[-1][1]


def add_glow(base: Image.Image, center: tuple[float, float], radius: float,
             color: tuple[int, int, int], opacity: float) -> Image.Image:
    small = 256
    cx, cy = center[0] * (small - 1), center[1] * (small - 1)
    radius_px = radius * small
    alphas = []
    for y in range(small):
        for x in range(small):
            distance = math.hypot(x - cx, y - cy)
            strength = max(0.0, 1.0 - distance / radius_px)
            alphas.append(round(255 * opacity * strength))
    alpha = Image.new("L", (small, small))
    alpha.putdata(alphas)
    alpha = alpha.resize(base.size, Image.Resampling.BICUBIC)
    glow = Image.new("RGBA", base.size, (*color, 0))
    glow.putalpha(alpha)
    return Image.alpha_composite(base, glow)


def render_background() -> Image.Image:
    size = MASTER_SIZE
    pixels = []
    for y in range(size):
        for x in range(size):
            pixels.append((*gradient_color((x + y) / (2 * (size - 1))), 255))
    background = Image.new("RGBA", (size, size))
    background.putdata(pixels)
    background = add_glow(background, (0.08, 0.05), 0.78, (130, 220, 255), 0.15)
    return add_glow(background, (0.95, 0.95), 0.65, (60, 245, 235), 0.16)


def cubic_points(p0, p1, p2, p3, steps: int = 32):
    points = []
    for index in range(steps + 1):
        t = index / steps
        u = 1.0 - t
        points.append((
            u ** 3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t ** 3 * p3[0],
            u ** 3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t ** 3 * p3[1],
        ))
    return points


def draw_mark(draw: ImageDraw.ImageDraw, scale: float, fill, dy: float = 0.0) -> None:
    def box(values):
        x0, y0, x1, y1 = values
        return tuple(round(value * scale) for value in (x0, y0 + dy, x1, y1 + dy))

    def rectangle(values, radius):
        draw.rounded_rectangle(box(values), radius=round(radius * scale), fill=fill)

    rectangle((432, 224, 592, 792), 32)
    rectangle((432, 632, 800, 792), 32)
    rectangle((192, 288, 832, 352), 32)
    rectangle((276, 336, 316, 472), 20)
    rectangle((708, 336, 748, 472), 20)

    for offset in (0, 432):
        local = [(192, 448), (400, 448)]
        local += cubic_points((400, 448), (392, 504), (360, 552), (296, 552))[1:]
        local += cubic_points((296, 552), (232, 552), (200, 504), (192, 448))[1:]
        draw.polygon([
            (round((x + offset) * scale), round((y + dy) * scale))
            for x, y in local
        ], fill=fill)


def render_overlay(size: int) -> Image.Image:
    """Glass tile and mark on transparency, also used by adaptive foregrounds."""
    scale = size / MASTER_SIZE
    overlay = Image.new("RGBA", (size, size), (0, 0, 0, 0))

    tile_mask = Image.new("L", (size, size), 0)
    tile_draw = ImageDraw.Draw(tile_mask)
    tile_draw.rounded_rectangle(
        tuple(round(value * scale) for value in (144, 144, 880, 880)),
        radius=round(208 * scale), fill=255,
    )
    alpha = Image.new("L", (1, size))
    alpha.putdata([round(26 + (6 - 26) * y / (size - 1)) for y in range(size)])
    alpha = alpha.resize((size, size))
    tile = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    tile.putalpha(alpha)
    overlay.paste(tile, (0, 0), tile_mask)
    ImageDraw.Draw(overlay).rounded_rectangle(
        tuple(round(value * scale) for value in (144, 144, 880, 880)),
        radius=round(208 * scale), outline=(255, 255, 255, 36), width=max(1, round(6 * scale)),
    )

    shadow_mask = Image.new("L", (size, size), 0)
    draw_mark(ImageDraw.Draw(shadow_mask), scale, 255, dy=14)
    shadow_mask = shadow_mask.filter(ImageFilter.GaussianBlur(radius=18 * scale))
    shadow_mask = shadow_mask.point(lambda value: round(value * 56 / 255))
    shadow = Image.new("RGBA", (size, size), (0, 18, 40, 0))
    shadow.putalpha(shadow_mask)
    overlay = Image.alpha_composite(overlay, shadow)

    mark = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw_mark(ImageDraw.Draw(mark), scale, (255, 255, 255, 255))
    return Image.alpha_composite(overlay, mark)


def rounded_image(image: Image.Image) -> Image.Image:
    rounded = image.convert("RGBA").copy()
    mask = Image.new("L", image.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, image.width - 1, image.height - 1),
        radius=round(image.width * 0.21875), fill=255,
    )
    rounded.putalpha(mask)
    return rounded


def save_png(image: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG", optimize=True)


def centered_text(draw: ImageDraw.ImageDraw, center_x: int, y: int, text: str,
                  font: ImageFont.ImageFont, fill: str) -> None:
    bounds = draw.textbbox((0, 0), text, font=font)
    draw.text((center_x - (bounds[2] - bounds[0]) / 2, y), text, font=font, fill=fill)


def make_preview(rounded: Image.Image) -> None:
    preview = Image.new("RGB", (1280, 760), "#EEF3F8")
    draw = ImageDraw.Draw(preview)
    title = ImageFont.load_default(size=42)
    subtitle = ImageFont.load_default(size=21)
    label = ImageFont.load_default(size=19)
    body = ImageFont.load_default(size=18)
    draw.text((56, 38), "LittleLaw", font=title, fill="#071A35")
    draw.text((56, 96), "L + balance / deep blue + cyan glass", font=subtitle, fill="#38516B")

    large = rounded.resize((360, 360), RESAMPLE)
    preview.paste(large, (56, 160), large)
    draw.text((56, 552), "Clear at native small sizes", font=subtitle, fill="#071A35")
    draw.text((56, 592), "Solid pans, broad strokes and no lettering inside the mark.", font=body, fill="#52677B")
    draw.text((56, 624), "Opaque square assets for iOS; rounded assets for desktop and legacy Android.", font=body, fill="#52677B")

    for index, icon_size in enumerate((16, 24, 32, 48, 64, 96)):
        column, row = index % 3, index // 3
        x, y = 500 + column * 238, 160 + row * 230
        card_fill = "#FFFFFF" if index % 2 == 0 else "#10243D"
        label_fill = "#38516B" if index % 2 == 0 else "#D8E9F5"
        draw.rounded_rectangle((x, y, x + 210, y + 190), radius=24, fill=card_fill)
        icon = rounded.resize((icon_size, icon_size), RESAMPLE)
        icon_x = x + (210 - icon_size) // 2
        icon_y = y + 24 + (104 - icon_size) // 2
        preview.paste(icon, (icon_x, icon_y), icon)
        centered_text(draw, x + 105, y + 148, f"{icon_size} px", label, label_fill)

    draw.text((500, 642), "Palette", font=label, fill="#38516B")
    for index, color in enumerate(("#06162E", "#0A4267", "#007F91", "#FFFFFF")):
        x = 600 + index * 116
        draw.rounded_rectangle((x, 636, x + 96, 676), radius=12, fill=color, outline="#CBD7E2")
    save_png(preview, BRANDING / "preview.png")


def load_raster_master() -> Image.Image | None:
    """新品牌母版:玻璃盾牌+气泡尾巴+锁孔(icon_master.b64,1024 方图)。
    存在则优先于旧矢量绘制;母版以 base64 文本入库(二进制推送通道受限)。"""
    path = BRANDING / "icon_master.b64"
    if not path.exists():
        return None
    raw = base64.b64decode("".join(path.read_text(encoding="utf-8").split()))
    return Image.open(io.BytesIO(raw)).convert("RGB").resize(
        (MASTER_SIZE, MASTER_SIZE), RESAMPLE)


def generate() -> None:
    BRANDING.mkdir(parents=True, exist_ok=True)
    (BRANDING / "littlelaw_icon.svg").write_text(build_svg(), encoding="utf-8", newline="\n")

    raster = load_raster_master()
    high_size = MASTER_SIZE * RENDER_SCALE
    if raster is not None:
        from PIL import ImageFilter
        background = raster.filter(ImageFilter.GaussianBlur(60))
        high_background = background.resize((high_size, high_size), Image.Resampling.BICUBIC)
        high_master = raster.resize((high_size, high_size), RESAMPLE).convert("RGBA")
        # 自适应前景:母版缩进安全区(72%)的圆角版,背景为母版重模糊。
        inset = round(high_size * 0.14)
        fg = rounded_image(high_master).resize(
            (high_size - inset * 2, high_size - inset * 2), RESAMPLE)
        high_overlay = Image.new("RGBA", (high_size, high_size), (0, 0, 0, 0))
        high_overlay.alpha_composite(fg, (inset, inset))
        high_rounded = rounded_image(high_master)
    else:
        background = render_background()
        high_background = background.resize((high_size, high_size), Image.Resampling.BICUBIC)
        high_overlay = render_overlay(high_size)
        high_master = Image.alpha_composite(high_background, high_overlay)
        high_rounded = rounded_image(high_master)

    master = high_master.resize((MASTER_SIZE, MASTER_SIZE), RESAMPLE).convert("RGB")
    rounded = high_rounded.resize((MASTER_SIZE, MASTER_SIZE), RESAMPLE)
    save_png(master, BRANDING / "littlelaw_icon_1024.png")
    save_png(rounded, BRANDING / "littlelaw_icon_rounded_1024.png")
    make_preview(rounded)

    for density, icon_size in ANDROID_LEGACY.items():
        target = ANDROID_RES / f"mipmap-{density}" / "ic_launcher.png"
        save_png(high_rounded.resize((icon_size, icon_size), RESAMPLE), target)
    for density, icon_size in ANDROID_ADAPTIVE.items():
        directory = ANDROID_RES / f"mipmap-{density}"
        save_png(background.resize((icon_size, icon_size), RESAMPLE).convert("RGB"),
                 directory / "ic_launcher_background.png")
        save_png(high_overlay.resize((icon_size, icon_size), RESAMPLE),
                 directory / "ic_launcher_foreground.png")
    adaptive_xml = ANDROID_RES / "mipmap-anydpi-v26" / "ic_launcher.xml"
    adaptive_xml.parent.mkdir(parents=True, exist_ok=True)
    adaptive_xml.write_text("""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
""", encoding="utf-8", newline="\n")

    for filename, icon_size in IOS_SIZES.items():
        save_png(high_master.resize((icon_size, icon_size), RESAMPLE).convert("RGB"), IOS_ICONS / filename)
    for filename, icon_size in MACOS_SIZES.items():
        save_png(high_rounded.resize((icon_size, icon_size), RESAMPLE), MACOS_ICONS / filename)

    WINDOWS_ICON.parent.mkdir(parents=True, exist_ok=True)
    rounded.save(WINDOWS_ICON, format="ICO", sizes=[(size, size) for size in ICO_SIZES])
    print(f"Generated LittleLaw icons under {APP_ROOT}")


def load_png(path: Path, expected_size: int | tuple[int, int], mode: str | None = None) -> Image.Image:
    if not path.is_file():
        raise ValueError(f"Missing PNG: {path}")
    expected_geometry = (expected_size, expected_size) if isinstance(expected_size, int) else expected_size
    with Image.open(path) as image:
        image.load()
        if image.format != "PNG" or image.size != expected_geometry:
            raise ValueError(f"Bad PNG geometry: {path}: {image.format} {image.size}, expected {expected_geometry}")
        if mode and image.mode != mode:
            raise ValueError(f"Bad PNG mode: {path}: {image.mode}, expected {mode}")
        return image.copy()


def validate_contents(directory: Path, expected_files: dict[str, int], apple_platform: str) -> None:
    contents_path = directory / "Contents.json"
    contents = json.loads(contents_path.read_text(encoding="utf-8"))
    referenced = set()
    checked = set()
    for entry in contents["images"]:
        filename = entry["filename"]
        referenced.add(filename)
        points = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].rstrip("x"))
        expected_size = round(points * scale)
        if filename not in expected_files or expected_files[filename] != expected_size:
            raise ValueError(f"Unexpected Contents.json slot: {contents_path}: {entry}")
        if filename in checked:
            continue
        checked.add(filename)
        expected_mode = "RGB" if apple_platform == "iOS" else "RGBA"
        image = load_png(directory / filename, expected_size, expected_mode)
        if apple_platform == "macOS" and image.getpixel((0, 0))[3] != 0:
            raise ValueError(f"Rounded macOS icon must have transparent corners: {filename}")
        print(f"OK {apple_platform:7} {filename:34} {expected_size:4}x{expected_size:<4} {image.mode}")
    if referenced != set(expected_files):
        raise ValueError(f"Contents.json file set mismatch: {contents_path}")
    print(f"OK {apple_platform} Contents.json: {len(contents['images'])} slots, {len(referenced)} unique PNGs")


def validate() -> None:
    svg_path = BRANDING / "littlelaw_icon.svg"
    svg_root = ET.parse(svg_path).getroot()
    if not svg_root.tag.endswith("svg") or svg_root.attrib.get("viewBox") != "0 0 1024 1024":
        raise ValueError("Invalid source SVG viewBox")
    load_png(BRANDING / "littlelaw_icon_1024.png", 1024, "RGB")
    load_png(BRANDING / "littlelaw_icon_rounded_1024.png", 1024, "RGBA")
    load_png(BRANDING / "preview.png", (1280, 760), "RGB")

    for density, icon_size in ANDROID_LEGACY.items():
        path = ANDROID_RES / f"mipmap-{density}" / "ic_launcher.png"
        image = load_png(path, icon_size, "RGBA")
        if image.getpixel((0, 0))[3] != 0:
            raise ValueError(f"Legacy Android icon must have transparent corners: {path}")
        print(f"OK Android {density:7} ic_launcher.png              {icon_size:4}x{icon_size:<4} RGBA")
    for density, icon_size in ANDROID_ADAPTIVE.items():
        for layer in ("background", "foreground"):
            path = ANDROID_RES / f"mipmap-{density}" / f"ic_launcher_{layer}.png"
            expected_mode = "RGB" if layer == "background" else "RGBA"
            image = load_png(path, icon_size, expected_mode)
            print(f"OK Android {density:7} ic_launcher_{layer:10}.png     {icon_size:4}x{icon_size:<4} {image.mode}")
    adaptive_path = ANDROID_RES / "mipmap-anydpi-v26" / "ic_launcher.xml"
    adaptive_root = ET.parse(adaptive_path).getroot()
    android_name = "{http://schemas.android.com/apk/res/android}drawable"
    if adaptive_root.tag != "adaptive-icon":
        raise ValueError("Invalid Android adaptive icon root")
    if adaptive_root.find("background").attrib[android_name] != "@mipmap/ic_launcher_background":
        raise ValueError("Invalid Android adaptive background reference")
    if adaptive_root.find("foreground").attrib[android_name] != "@mipmap/ic_launcher_foreground":
        raise ValueError("Invalid Android adaptive foreground reference")
    print("OK Android adaptive-icon XML references")

    validate_contents(IOS_ICONS, IOS_SIZES, "iOS")
    validate_contents(MACOS_ICONS, MACOS_SIZES, "macOS")

    with Image.open(WINDOWS_ICON) as ico:
        ico.load()
        actual_sizes = {tuple(size) for size in ico.info.get("sizes", set())}
        expected_sizes = {(size, size) for size in ICO_SIZES}
        if ico.format != "ICO" or actual_sizes != expected_sizes:
            raise ValueError(f"Bad ICO sizes: {sorted(actual_sizes)}, expected {sorted(expected_sizes)}")
    print(f"OK Windows app_icon.ico: {', '.join(str(size) for size in ICO_SIZES)} px")
    print("All LittleLaw icon assets passed validation.")


def generate_icns(destination: Path) -> None:
    if platform.system() != "Darwin":
        raise RuntimeError("ICNS generation requires macOS iconutil; use --icns on a Mac build host.")
    destination = destination.resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    names = {
        "icon_16x16.png": "app_icon_16.png",
        "icon_16x16@2x.png": "app_icon_32.png",
        "icon_32x32.png": "app_icon_32.png",
        "icon_32x32@2x.png": "app_icon_64.png",
        "icon_128x128.png": "app_icon_128.png",
        "icon_128x128@2x.png": "app_icon_256.png",
        "icon_256x256.png": "app_icon_256.png",
        "icon_256x256@2x.png": "app_icon_512.png",
        "icon_512x512.png": "app_icon_512.png",
        "icon_512x512@2x.png": "app_icon_1024.png",
    }
    with tempfile.TemporaryDirectory(prefix="littlelaw-icon-") as temporary:
        iconset = Path(temporary) / "LittleLaw.iconset"
        iconset.mkdir()
        for target_name, source_name in names.items():
            shutil.copyfile(MACOS_ICONS / source_name, iconset / target_name)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(destination)], check=True)
    print(f"Generated {destination}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="validate existing assets without writing files")
    parser.add_argument("--icns", type=Path, help="also create an ICNS on macOS using iconutil")
    args = parser.parse_args()
    if args.check and args.icns:
        parser.error("--check and --icns cannot be used together")
    if args.check:
        validate()
    else:
        generate()
        validate()
        if args.icns:
            generate_icns(args.icns)


if __name__ == "__main__":
    main()
