"""Copy an app's local store materials into the desktop review layout."""

from __future__ import annotations

import json
import os
import re
import shutil
from pathlib import Path

from PIL import Image

from render_previews import DEFAULT_FONTS, font_path, load_font, parse_hex
from validate_release_kit import (
    IMAGE_SUFFIXES, IPAD_ACCEPTED, IPAD_REQUIRED, IPHONE_ACCEPTED, IPHONE_REQUIRED,
    accepted_play_shape, has_alpha, infer_ipad_support, play_group,
)


LISTING_TEXT = re.compile(
    r"(?:description|short-description|keywords|subtitle|name|title|promotional-text)"
    r"-[a-z]{2,3}(?:-[a-zA-Z0-9]{2,8})*\.txt"
)
PLAY_ICONS = ("app-icon.png", "app-icon-512.png", "icon-512.png")
QA_NOTES = {"IOS_CAPTURE.md", "ANDROID_CAPTURE.md", "QA_REPORT.md"}
LISTING_FIELDS = {"name", "apple_subtitle", "apple_promotional_text", "play_locale", "play_title"}
COLORS = {"background_top", "background_bottom", "text_color", "muted_text_color"}
STYLES = COLORS | {"font_path"}
ITEM_FIELDS = STYLES | {"app_name", "headline", "icon", "kind", "locale", "output", "size", "source", "store", "subheadline"}
SYSTEM_FONTS = set(DEFAULT_FONTS) | {
    Path("/System/Library/Fonts/Avenir Next.ttc"),
    Path("/System/Library/Fonts/Hiragino Sans GB.ttc"),
    Path("/System/Library/Fonts/SFNS.ttf"),
    Path("/System/Library/Fonts/STHeiti Medium.ttc"),
    Path("/System/Library/Fonts/Supplemental/Arial Bold.ttf"),
}
INVALID_ASSET = (OSError, SyntaxError, ValueError, Image.DecompressionBombError)


def regular_file(path: Path, root: Path) -> bool:
    return path.is_relative_to(root) and path.is_file() and path.resolve() == path


def copy_file(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)


def read_object(path: Path) -> dict:
    payload = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(payload, dict):
        raise ValueError("JSON 顶层应为对象")
    return payload


def check_listing_text(path: Path, notes: list[str]) -> None:
    content = path.read_text(encoding="utf-8").strip()
    if not content:
        raise ValueError("文案为空")
    # Field names prefix locale tags such as zh-Hans and en-US.
    for name, limit, count in (
        ("short-description", 80, len(content)),
        ("description", 4000, len(content)),
        ("keywords", 100, len(content.encode("utf-8"))),
        ("subtitle", 30, len(content)),
        ("promotional-text", 170, len(content)),
    ):
        if path.stem.startswith(name + "-"):
            if count > limit:
                notes.append(f"{path.name} 长度为 {count}，超过上限 {limit}。")
            if name == "short-description" and len(content.splitlines()) != 1:
                notes.append(f"{path.name} 的 Google Play 短描述需为单行。")
            break


def copy_listing(source: Path, destination: Path, app_root: Path, store: str, notes: list[str]) -> None:
    names = {"icon-1024.png", "listing-fields.json"} if store == "app_store" else set()
    if source.is_dir() and source.resolve() == source:
        for path in sorted(source.iterdir()):
            if not (path.name in names or LISTING_TEXT.fullmatch(path.name)) or not regular_file(path, app_root):
                continue
            try:
                if path.suffix == ".png":
                    if image_size(path, None) != (1024, 1024):
                        raise ValueError("图标应为 1024 × 1024")
                elif path.suffix == ".json":
                    fields = read_object(path)
                    if not all(
                        isinstance(values, dict) and set(values) <= LISTING_FIELDS
                        and all(isinstance(value, str) for value in values.values())
                        for values in fields.values()
                    ):
                        raise ValueError("字段不符合商店文案格式")
                else:
                    check_listing_text(path, notes)
                copy_file(path, destination / path.name)
            except INVALID_ASSET as error:
                notes.append(f"{source.name}/{path.name} 无法收录（{error}）。")
    required = ("description-en.txt", "keywords-en.txt") if store == "app_store" else ("short-description-en.txt",)
    for name in required:
        if not (destination / name).is_file():
            notes.append(f"缺少可用的 {source.name}/{name}。")


def valid_dimensions(size: tuple[int, int], store: str, feature: bool = False) -> bool:
    if store == "app_store":
        return size in IPHONE_ACCEPTED | IPAD_ACCEPTED
    if feature:
        return size == (1024, 500)
    return accepted_play_shape(size)


def image_size(path: Path, store: str | None) -> tuple[int, int]:
    with Image.open(path) as image:
        expected = "PNG" if path.suffix.lower() == ".png" else "JPEG"
        if image.format != expected or getattr(image, "n_frames", 1) != 1:
            raise ValueError("需要单帧 PNG 或 JPEG")
        size = image.size
        if store and (has_alpha(image) or "transparency" in image.info):
            raise ValueError("商店成品含透明通道")
        feature = "feature-graphic" in path.stem.casefold()
        if store and not valid_dimensions(size, store, feature):
            raise ValueError(f"商店成品尺寸不符（{size[0]} × {size[1]}）")
        if store == "google_play" and image.mode != "RGB":
            raise ValueError(f"Google Play 成品颜色格式不符（{image.mode}）")
        if expected == "PNG":
            image.verify()
        else:
            image.load()
        return size


def copy_play_icon(source: Path, destination: Path, app_root: Path, notes: list[str]) -> None:
    for name in PLAY_ICONS:
        path = source / name
        if regular_file(path, app_root):
            try:
                if image_size(path, None) != (512, 512) or path.stat().st_size > 1024 * 1024:
                    raise ValueError("图标应为 512 × 512 且不超过 1 MB")
                copy_file(path, destination / "app-icon.png")
                return
            except INVALID_ASSET as error:
                notes.append(f"Google Play 图标 {path.name} 无法收录（{error}）。")
    notes.append("缺少可用的 Google Play 图标。")


def copy_images(source: Path, destination: Path, app_root: Path, store: str, notes: list[str]) -> dict[Path, tuple[int, int]]:
    copied = {}
    for group in ("source", "final", "qa"):
        folder = source / group
        if not folder.is_dir() or folder.resolve() != folder:
            continue
        for path in sorted(folder.rglob("*")):
            relative = path.relative_to(source)
            if not regular_file(path, app_root) or any(part.startswith(".") for part in relative.parts):
                continue
            try:
                if path.suffix.lower() in IMAGE_SUFFIXES:
                    size = image_size(path, store if group == "final" else None)
                    copy_file(path, destination / relative)
                    copied[relative] = size
                elif group == "qa" and path.parent == folder and path.name in QA_NOTES:
                    copy_file(path, destination / relative)
            except INVALID_ASSET as error:
                notes.append(f"{source.name}/{relative} 无法收录（{error}）。")
    for group, label in (("source", "原图"), ("final", "成品"), ("qa", "检查拼图")):
        if not any(path.parts[0] == group for path in copied):
            notes.append(f"缺少可用的 {source.name} {label}。")
    return copied


def nearby_font_license(font: Path, app_root: Path) -> Path:
    family = font.stem.split("-", 1)[0]
    for name in (f"OFL-{family}.txt", f"LICENSE-{family}.txt", "OFL.txt", "LICENSE.txt"):
        license_path = font.parent / name
        if regular_file(license_path, app_root):
            content = license_path.read_text(encoding="utf-8").casefold()
            if "sil open font license" in content or "apache license" in content or "permission is hereby granted, free of charge" in content:
                return license_path
    raise ValueError(f"字体 {font.name} 缺少相邻的可再分发许可")


def copy_dependency(source: Path, destination: Path) -> None:
    if not destination.exists():
        copy_file(source, destination)
    elif destination.read_bytes() != source.read_bytes():
        raise ValueError(f"预览依赖文件名冲突（{destination.name}）")


def rebase_dependencies(records: list[dict], source: Path, destination: Path, app_root: Path, output: Path) -> None:
    rebased: dict[tuple[str, str], str] = {}
    for record in records:
        for key in COLORS & record.keys():
            parse_hex(str(record[key]))
        for key in ("icon", "font_path"):
            if key not in record:
                continue
            value = record[key]
            if not isinstance(value, str) or not value.strip():
                raise ValueError(f"预览规格 {key} 路径无效")
            cache_key = key, value
            if cache_key not in rebased:
                original = Path(os.path.abspath(source / value))
                if key == "font_path" and original in SYSTEM_FONTS:
                    installed = font_path(original)
                    load_font(installed, 20)
                    rebased[cache_key] = record[key] = str(installed)
                    continue
                if not regular_file(original, app_root):
                    raise ValueError(f"预览规格 {key} 未指向当前应用的普通文件")
                if key == "icon":
                    if original.suffix.lower() not in IMAGE_SUFFIXES:
                        raise ValueError("预览图标格式无效")
                    image_size(original, None)
                    target = destination / "source" / f"app-icon{original.suffix.lower()}"
                else:
                    if original.suffix.lower() not in {".ttf", ".otf", ".ttc"}:
                        raise ValueError("预览字体格式无效")
                    load_font(original, 20)
                    license_path = nearby_font_license(original, app_root)
                    target = output / "fonts" / original.name
                    copy_dependency(license_path, target.with_name(license_path.name))
                copy_dependency(original, target)
                rebased[cache_key] = os.path.relpath(target, destination)
            record[key] = rebased[cache_key]


def preview_image_path(value: object, group: str) -> Path:
    path = Path(value) if isinstance(value, str) else Path()
    if (len(path.parts) < 2 or path.parts[0] != group or ".." in path.parts
            or any(part.startswith(".") for part in path.parts) or path.suffix.lower() not in IMAGE_SUFFIXES):
        raise ValueError(f"预览规格路径应位于 {group}/ 下")
    return path


def rebase_spec(source: Path, destination: Path, store: str, app_name: str,
                app_root: Path, output: Path, images: dict[Path, tuple[int, int]], notes: list[str]) -> None:
    spec_path = source / "preview-spec.json"
    if not regular_file(spec_path, app_root):
        notes.append(f"缺少可用的 {source.name}/preview-spec.json。")
        return
    try:
        spec = read_object(spec_path)
        if spec.get("schema_version") not in (1, 2) or spec.get("store", store) != store:
            raise ValueError("规格版本或商店无效")
        if str(spec.get("app_name", app_name)).casefold() != app_name.casefold():
            raise ValueError("规格中的应用名称与当前应用不符")
        defaults, items = spec.get("defaults", {}), spec.get("items")
        if not isinstance(defaults, dict) or not isinstance(items, list) or not items:
            raise ValueError("缺少有效的默认样式或截图条目")
        packaged = {key: spec[key] for key in ("schema_version", "app_name", "icon", "font_path") if key in spec}
        if isinstance(spec.get("provenance"), str):
            packaged["provenance"] = spec["provenance"]
        packaged.update(store=store, qa_dir="qa", defaults={k: v for k, v in defaults.items() if k in STYLES})
        packaged_items = []
        outputs = set()
        for item in items:
            if not isinstance(item, dict) or item.get("store", store) != store:
                raise ValueError("截图条目无效或指向其他商店")
            fields = {key: value for key, value in item.items() if key in ITEM_FIELDS}
            kind = fields.get("kind", "screenshot")
            size, headline = fields.get("size"), fields.get("headline")
            if (not isinstance(size, list) or len(size) != 2 or not all(type(dim) is int for dim in size)
                    or not valid_dimensions(tuple(size), store, kind == "feature_graphic")
                    or not isinstance(headline, str) or not headline.strip()):
                raise ValueError("截图条目缺少有效尺寸或标题")
            if kind == "screenshot":
                capture = preview_image_path(fields.get("source"), "source")
                if capture not in images:
                    raise ValueError(f"规格引用的原图不可用（{capture}）")
            elif kind != "feature_graphic" or store != "google_play" or size != [1024, 500] or "source" in fields:
                raise ValueError("预览素材类型或特色横幅规格无效")
            target = preview_image_path(fields.get("output"), "final")
            if target in outputs:
                raise ValueError(f"预览规格重复输出（{target}）")
            outputs.add(target)
            if target not in images:
                notes.append(f"规格所列的 {source.name}/{target} 成品不可用。")
            elif images[target] != tuple(size):
                raise ValueError(f"成品尺寸与规格不同（{target}）")
            packaged_items.append(fields)
        rebase_dependencies([packaged, packaged["defaults"], *packaged_items], source, destination, app_root, output)
        packaged["items"] = packaged_items
        destination.mkdir(parents=True, exist_ok=True)
        (destination / spec_path.name).write_text(json.dumps(packaged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    except (TypeError, *INVALID_ASSET) as error:
        notes.append(f"{source.name}/preview-spec.json 无法收录（{error}）。")


def collect_assets(app_root: Path, output: Path, app_name: str) -> list[str]:
    """Copy release assets byte for byte, with local paths in preview specs."""
    app_root = app_root.resolve()
    assets = app_root / "artifacts"
    ios_listing = output / "iOS" / "app-store-listing"
    ios_previews = output / "iOS" / "app-store-previews"
    android = output / "Android" / "google-play-listing"
    notes: list[str] = []

    copy_listing(assets / "app-store-listing", ios_listing, app_root, "app_store", notes)
    copy_listing(assets / "google-play-listing", android, app_root, "google_play", notes)
    copy_play_icon(assets / "google-play-listing", android, app_root, notes)
    apple_keywords = ios_listing / "keywords-en.txt"
    if apple_keywords.is_file():
        copy_file(apple_keywords, android / apple_keywords.name)

    for source, destination, store in (
        (assets / "app-store-previews", ios_previews, "app_store"),
        (assets / "google-play-listing", android, "google_play"),
    ):
        images = copy_images(source, destination, app_root, store, notes)
        rebase_spec(source, destination, store, app_name, app_root, output, images, notes)
        finals = {path: size for path, size in images.items() if path.parts[0] == 'final'}
        if not finals:
            continue
        if store == 'app_store':
            if not any(size in IPHONE_REQUIRED for size in finals.values()):
                notes.append('App Store 缺少中等尺寸灵动岛 iPhone 的成品截图。')
            if infer_ipad_support(app_root) and not any(size in IPAD_REQUIRED for size in finals.values()):
                notes.append('当前应用支持 iPad，App Store 缺少 13 英寸 iPad 成品截图。')
        else:
            features = {path for path in finals if 'feature-graphic' in path.stem.casefold()}
            if not features:
                notes.append('缺少 Google Play 宣传图。')
            groups: dict[str, int] = {}
            for path in finals.keys() - features:
                name = play_group(path, Path('final'))
                groups[name] = groups.get(name, 0) + 1
            if sum(groups.values()) < 2:
                notes.append('Google Play 成品手机截图少于 2 张。')
            for name, count in sorted(groups.items()):
                if count > 8:
                    notes.append(f'Google Play {name} 的成品截图超过每组 8 张。')
    return notes
