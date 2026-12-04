"""Export the supplied PTDFX artwork at the app's platform icon sizes."""

import json
from pathlib import Path

from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / "assets" / "branding"
IOS_ASSETS = ROOT / "ios" / "Runner" / "Assets.xcassets"
ANDROID_RES = ROOT / "android" / "app" / "src" / "main" / "res"


def export(image, target, side):
    image.resize((side, side), Image.Resampling.LANCZOS).save(target, optimize=True)


def main():
    with Image.open(BRANDING / "ptdfx_icon_source.png") as source:
        artwork = source.convert("RGBA")

    # iOS applies its own corner mask and requires an opaque store icon.
    tile_color = artwork.getpixel((artwork.width // 2, 0))
    tile = Image.new("RGBA", artwork.size, tile_color)
    ios_icon = Image.alpha_composite(tile, artwork).convert("RGB")

    export(artwork, BRANDING / "filerecheck_icon_1024.png", 1024)

    icons = IOS_ASSETS / "AppIcon.appiconset"
    contents = json.loads((icons / "Contents.json").read_text(encoding="utf-8"))
    for item in contents["images"]:
        filename = item.get("filename")
        if filename:
            points = float(item["size"].split("x")[0])
            scale = int(item["scale"].rstrip("x"))
            export(ios_icon, icons / filename, round(points * scale))

    launch = IOS_ASSETS / "LaunchImage.imageset"
    for scale in (1, 2, 3):
        suffix = "" if scale == 1 else f"@{scale}x"
        export(artwork, launch / f"LaunchImage{suffix}.png", 152 * scale)

    densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for density, scale in densities.items():
        icon = ANDROID_RES / f"mipmap-{density}" / "ic_launcher.png"
        mark = ANDROID_RES / f"drawable-{density}" / "launch_mark.png"
        export(artwork, icon, round(48 * scale))
        export(artwork, mark, round(152 * scale))


if __name__ == "__main__":
    main()
