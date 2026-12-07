"""Package DDJFX's supplied brand images for its native targets (Python 3 and Pillow)."""

import json
from pathlib import Path

from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/brand"
IOS = ROOT / "ios/Runner/Assets.xcassets"
ANDROID = ROOT / "android/app/src/main/res"
ICON_RED = (217, 36, 50)
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def source_image(filename):
    with Image.open(SOURCE / filename) as image:
        return image.convert("RGBA")


def save_resized(image, size, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    image.resize((size, size), Image.Resampling.LANCZOS).save(destination, optimize=True)


def write_icons(icon):
    app_icon = IOS / "AppIcon.appiconset"
    catalog = json.loads((app_icon / "Contents.json").read_text(encoding="utf-8"))
    ios_icon = Image.new("RGBA", icon.size, ICON_RED)
    ios_icon.alpha_composite(icon)
    ios_icon = ios_icon.convert("RGB")
    for asset in catalog["images"]:
        if "filename" not in asset:
            continue
        points = float(asset["size"].split("x")[0])
        scale = int(asset["scale"].removesuffix("x"))
        save_resized(ios_icon, round(points * scale), app_icon / asset["filename"])

    for density, scale in DENSITIES.items():
        save_resized(icon, round(48 * scale), ANDROID / f"mipmap-{density}/ic_launcher.png")


def write_ios_launch(light_mark, dark_mark):
    launch = IOS / "LaunchImage.imageset"
    images = []
    for dark, mark in ((False, light_mark), (True, dark_mark)):
        for scale in range(1, 4):
            suffix = "" if scale == 1 else f"@{scale}x"
            name = f"LaunchImage{'-dark' if dark else ''}{suffix}.png"
            save_resized(mark, 64 * scale, launch / name)
            entry = {"idiom": "universal", "filename": name, "scale": f"{scale}x"}
            if dark:
                entry["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
            images.append(entry)
    catalog = {"images": images, "info": {"version": 1, "author": "xcode"}}
    (launch / "Contents.json").write_text(
        json.dumps(catalog, indent=2) + "\n", encoding="utf-8"
    )


def icon_foreground(icon):
    # Recover the glyph's opacity from white over the original red field.
    background_green = ICON_RED[1]
    alpha = Image.new("L", icon.size)
    alpha.putdata(
        [
            round(max(0, green - background_green) * opacity / (255 - background_green))
            for _, green, _, opacity in icon.getdata()
        ]
    )
    # Exclude color rounding at the transparent outer corners from the crop.
    bounds = alpha.point(lambda value: 255 if value >= 4 else 0).getbbox()
    glyph = Image.new("RGBA", icon.size, "white")
    glyph.putalpha(alpha)
    return glyph.crop(bounds)


def center_mark(mark, canvas_size, mark_size):
    centered = Image.new("RGBA", (canvas_size, canvas_size))
    glyph = mark.resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    margin = (canvas_size - mark_size) // 2
    centered.alpha_composite(glyph, (margin, margin))
    return centered


def write_android_marks(icon_mark, light_mark, dark_mark):
    for density, scale in DENSITIES.items():
        drawable = ANDROID / f"drawable-{density}"
        night = ANDROID / f"drawable-night-{density}"
        size = round(64 * scale)
        save_resized(light_mark, size, drawable / "launch_brand_mark.png")
        save_resized(dark_mark, size, night / "launch_brand_mark.png")

        # The visible glyph fits within the 66 dp safe circle of the 108 dp layer.
        adaptive = center_mark(icon_mark, round(108 * scale), round(50 * scale))
        adaptive.save(drawable / "launcher_brand_mark.png", optimize=True)
        notification = center_mark(dark_mark, round(24 * scale), round(18 * scale))
        notification.save(drawable / "ic_certificate_reminder.png", optimize=True)


def main():
    icon = source_image("app-icon.png")
    light_mark = source_image("launch-light.png")
    dark_mark = source_image("launch-dark.png")
    write_icons(icon)
    write_ios_launch(light_mark, dark_mark)
    write_android_marks(icon_foreground(icon), light_mark, dark_mark)


if __name__ == "__main__":
    main()
