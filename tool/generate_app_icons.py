#!/usr/bin/env python3
"""Generate the macOS, Windows and Android launcher icons from one PNG (requires Pillow)."""

import json
from pathlib import Path

from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/branding/mjolnir.png"
MAC = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
ANDROID = ROOT / "android/app/src/main/res"
RESAMPLE = Image.Resampling.LANCZOS
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def mac_icons(source):
    images = json.loads((MAC / "Contents.json").read_text())["images"]
    for filename in sorted({image["filename"] for image in images}):
        pixels = int(Path(filename).stem.rsplit("_", 1)[1])
        # Keep the native-looking Dock footprint of the previous asset.
        tile = round(pixels * 13 / 16)
        offset = (pixels - tile) // 2
        icon = Image.new("RGBA", (pixels, pixels))
        icon.paste(source.resize((tile, tile), RESAMPLE), (offset, offset))
        icon.save(MAC / filename)


def gradient_column(source):
    # The original has a vertical gradient. Sample outside the arrows, using
    # the middle only at the rounded top and bottom where the edge is clear.
    side = source.width
    column = Image.new("RGB", (1, side))
    for y in range(side):
        color = source.getpixel((side // 8, y))
        if color[3] != 255:
            color = source.getpixel((side // 2, y))
        column.putpixel((0, y), color[:3])
    return column


def isolate_foreground(icon, background):
    """Recover a transparent layer that composites to the original colors."""
    pixels = []
    for color, base in zip(icon.get_flattened_data(), background.get_flattened_data()):
        # Find the minimum alpha at which the blended RGB is representable.
        alpha = 0
        for value, bg in zip(color, base):
            if value == bg:
                continue
            difference = abs(value - bg)
            span = 255 - bg if value > bg else bg
            alpha = max(alpha, (255 * difference + span - 1) // span)
        if alpha:
            rgb = tuple(round(bg + (value - bg) * 255 / alpha) for value, bg in zip(color, base))
            pixels.append((*rgb, alpha))
        else:
            pixels.append((0, 0, 0, 0))
    foreground = Image.new("RGBA", icon.size)
    foreground.putdata(pixels)
    return foreground


def android_icons(source):
    gradient = gradient_column(source)
    for density, scale in DENSITIES.items():
        pixels = round(48 * scale)
        source.resize((pixels, pixels), RESAMPLE).save(ANDROID / f"mipmap-{density}/ic_launcher.png")

        # Center the original art within the adaptive viewport. The arrows stay
        # inside the system's safe zone while the gradient reaches every edge.
        layer_size, tile = round(108 * scale), round(84 * scale)
        offset = (layer_size - tile) // 2
        tile_background = gradient.resize((tile, tile), RESAMPLE)
        color = tile_background.copy()
        art = source.resize((tile, tile), RESAMPLE)
        color.paste(art.convert("RGB"), mask=art.getchannel("A"))
        column = tile_background.crop((0, 0, 1, tile))
        extended_column = Image.new("RGB", (1, layer_size))
        extended_column.paste(column.getpixel((0, 0)), (0, 0, 1, offset))
        extended_column.paste(column, (0, offset))
        extended_column.paste(column.getpixel((0, tile - 1)), (0, offset + tile, 1, layer_size))
        background = extended_column.resize((layer_size, layer_size))
        foreground = Image.new("RGBA", background.size)
        foreground.paste(isolate_foreground(color, tile_background), (offset, offset))

        # The green/red difference isolates the arrows without tinting their shadows.
        red, green, _ = color.split()
        green_excess = ImageChops.subtract(green, red)
        mask = green_excess.point(lambda value: max(0, min(255, round((value - 5) * 255 / 132))))
        monochrome = Image.new("RGBA", background.size, "white")
        alpha = Image.new("L", background.size)
        alpha.paste(mask, (offset, offset))
        monochrome.putalpha(alpha)

        directory = ANDROID / f"drawable-{density}"
        directory.mkdir(parents=True, exist_ok=True)
        for name, image in [("background", background), ("foreground", foreground), ("monochrome", monochrome)]:
            image.save(directory / f"mjolnir_icon_{name}.png")


def windows_icons(source):
    source.save(ROOT / "windows/runner/resources/app_icon.ico", format="ICO",
                sizes=[(size, size) for size in (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)])


def main():
    with Image.open(SOURCE) as image:
        if image.width != image.height:
            raise ValueError("The launcher icon master must be square")
        source = image.convert("RGBA")
    mac_icons(source)
    windows_icons(source)
    android_icons(source)


if __name__ == "__main__":
    main()
