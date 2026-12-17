"""Stage App Review documents from prepared, reviewer-facing notes."""

from __future__ import annotations

import re
import shutil
from collections.abc import Iterator
from os.path import abspath
from pathlib import Path
from urllib.parse import quote, urlsplit
from xml.etree import ElementTree
from zipfile import BadZipFile, ZipFile


NOTES_STEM = Path("artifacts/release-kit/review-notes-en")
NOTES_SUFFIXES = (".docx", ".txt", ".md")
VIDEO_SUFFIXES = {".avi", ".m4v", ".mkv", ".mov", ".mp4", ".mpeg", ".mpg", ".qt", ".webm", ".wmv"}
NOTES_FILENAME = "回复.docx"
GUIDE_FILENAME = "App审核信息填写说明.md"
APP_REVIEW_URL = (
    "https://developer.apple.com/help/app-store-connect/reference/"
    "app-information/platform-version-information/#app-review-information"
)
NOTES_BYTE_LIMIT = 4000


def collect_review_documents(
    app_root: Path,
    ios_output: Path,
    app_name: str,
    bundle_id: str | None,
    *,
    notes: Path | None,
    support_url: str | None,
    privacy_en: str | None,
    privacy_zh: str | None,
) -> list[str]:
    """Write the guide and any supplied Word notes to a package staging directory."""
    app_root = app_root.resolve()
    ios_output.mkdir(parents=True, exist_ok=True)
    warnings: list[str] = []
    notes = notes.expanduser() if notes is not None else None
    project_relative = notes is None or not notes.is_absolute()
    if notes is None:
        candidates = (app_root / NOTES_STEM.with_suffix(suffix) for suffix in NOTES_SUFFIXES)
        notes = next((path for path in candidates if path.is_file()), None)
    else:
        notes = app_root / notes

    notes_ready = False
    if notes is None:
        warnings.append(f"缺少英文审核说明。请提供 {NOTES_STEM}.docx、.txt 或 .md。")
    else:
        try:
            resolved = notes.resolve(strict=True)
            if resolved != Path(abspath(notes)):
                raise ValueError("请提供审核说明的实际路径，避免使用符号链接。")
            if project_relative and not resolved.is_relative_to(app_root):
                raise ValueError("项目相对路径的审核说明须位于当前应用目录内。")
            byte_count = _prepare_notes(notes, ios_output / NOTES_FILENAME, app_name)
            notes_ready = True
            if byte_count > NOTES_BYTE_LIMIT:
                warnings.append(
                    f"英文审核说明正文约 {byte_count} 字节，超过 App Store Connect 备注的 "
                    f"{NOTES_BYTE_LIMIT} 字节上限。"
                )
        except (OSError, ValueError, KeyError, BadZipFile, ElementTree.ParseError, ImportError, RuntimeError) as error:
            warnings.append(f"无法整理英文审核说明（{notes.name}）。{error}")

    guide = _review_guide(app_name, bundle_id, notes_ready, support_url, privacy_en, privacy_zh)
    (ios_output / GUIDE_FILENAME).write_text(guide, encoding="utf-8")
    return warnings


def _prepare_notes(source: Path, output: Path, app_name: str) -> int:
    suffix = source.suffix.lower()
    if not source.is_file():
        raise FileNotFoundError(source)
    if suffix == ".docx":
        with ZipFile(source) as archive:
            if any(Path(name).suffix.lower() in VIDEO_SUFFIXES for name in archive.namelist()):
                raise ValueError("审核 Word 内含演示视频，请提供去掉视频的审核说明。")
            document = ElementTree.fromstring(archive.read("word/document.xml"))
        paragraphs = (
            "".join(node.text or "" for node in paragraph.iterfind(".//{*}t"))
            for paragraph in document.iterfind(".//{*}body//{*}p")
        )
        text = "\n".join(paragraphs).strip()
        _check_notes_content(text, app_name)
        if source.resolve() != output.resolve():
            shutil.copy2(source, output)
        return len(text.encode("utf-8"))
    if suffix not in NOTES_SUFFIXES:
        raise ValueError("请选择 .docx、UTF-8 .txt 或 .md 格式的审核说明。")

    text = source.read_text(encoding="utf-8-sig").strip()
    _check_notes_content(text, app_name)
    return _write_notes(text, output, app_name, markdown=suffix == ".md")


def _check_notes_content(text: str, app_name: str) -> None:
    if not text:
        raise ValueError("文件中没有可复制的备注正文。")
    name = re.escape(" ".join(app_name.split()))
    if not re.search(rf"(?<!\w){name}(?!\w)", " ".join(text.split()), re.IGNORECASE):
        raise ValueError(f"审核说明正文须明确写出应用名称 {app_name}。")


def _note_paragraphs(text: str, markdown: bool) -> Iterator[tuple[str, str]]:
    """Keep paragraphs and list items, with simple Markdown headings and inline markup."""
    for block in re.split(r"\n\s*\n", text):
        paragraph = []
        for line in block.splitlines():
            line = line.strip()
            heading = re.fullmatch(r"#{1,6}\s+(.+)", line) if markdown else None
            item = re.fullmatch(r"([-*+]|\d+[.)])\s+(.+)", line)
            if heading or item:
                if paragraph:
                    yield "Normal", "\n".join(paragraph)
                    paragraph = []
                if heading:
                    yield "Heading 1", heading[1]
                elif item and item[1] in "-*+":
                    yield "List Bullet", item[2]
                else:
                    yield "Normal", line
            else:
                paragraph.append(line)
        if paragraph:
            yield "Normal", "\n".join(paragraph)


def _write_notes(text: str, output: Path, app_name: str, *, markdown: bool) -> int:
    try:
        from docx import Document
        from docx.oxml.ns import qn
        from docx.shared import Inches, Mm, Pt, RGBColor
    except ImportError as error:
        raise ImportError("从纯文本生成 Word 需要 python-docx。也可提供已排版的 .docx。") from error

    document = Document()
    document.core_properties.title = f"{app_name} App Review Notes"
    document.core_properties.author = ""
    section = document.sections[0]
    section.page_width = Mm(210)
    section.page_height = Mm(297)
    section.top_margin = section.bottom_margin = Inches(1)
    section.left_margin = section.right_margin = Inches(1.15)

    for name in ("Normal", "Title", "Heading 1", "List Bullet"):
        style = document.styles[name]
        style.font.name = "Calibri"
        style.font.size = Pt({"Title": 18, "Heading 1": 13}.get(name, 11))
        style.font.color.rgb = RGBColor(0, 0, 0)
        style.paragraph_format.line_spacing = 1.15
        style.paragraph_format.space_after = Pt(8)
    title_properties = document.styles["Title"].element.find(qn("w:pPr"))
    if title_properties is not None:
        title_border = title_properties.find(qn("w:pBdr"))
        if title_border is not None:
            title_properties.remove(title_border)

    rendered: list[str] = []
    for style, content in _note_paragraphs(text, markdown):
        if markdown:
            content = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r"\1 (\2)", content)
            content = re.sub(r"(\*\*|__|`)(.+?)\1", r"\2", content)
        if style == "Heading 1" and not rendered:
            style = "Title"
        document.add_paragraph(content, style=style)
        rendered.append(content)
    document.save(output)
    return len("\n".join(rendered).encode("utf-8"))


def _review_guide(
    app_name: str,
    bundle_id: str | None,
    notes_ready: bool,
    support_url: str | None,
    privacy_en: str | None,
    privacy_zh: str | None,
) -> str:
    identifier = f"应用标识符为 `{bundle_id}`。" if bundle_id else "请核对待审构建的应用标识符。"
    notes = (
        f"将[英文审核说明]({NOTES_FILENAME})的正文复制到备注，按待审版本核对操作步骤。"
        if notes_ready
        else "待补充英文审核说明。请填写审核员能复现的核心操作和测试所需条件。"
    )
    rows = [
        f"# {app_name} App 审核信息填写说明",
        "",
        f"在 App Store Connect 打开 {app_name} 的 iOS 版本页面，填写「App 审核信息」。{identifier}",
        "",
        "- **需要登录**　按待审版本的实际访问要求填写。若需登录，请在对应字段提供审核专用的有效账号和密码。",
        "- **联系信息**　填写负责审核沟通的联系人姓名、电话和邮箱。电话号码使用带国家或地区代码的国际格式。",
        f"- **备注**　{notes}备注上限为 {NOTES_BYTE_LIMIT} 字节。",
        "",
        "## 上架链接",
        "",
    ]
    for label, url in (("支持网页", support_url), ("英文隐私政策", privacy_en), ("简体中文隐私政策", privacy_zh)):
        try:
            address = urlsplit(url or "")
            valid = address.scheme in {"http", "https"} and address.hostname is not None
        except ValueError:
            valid = False
        if valid and url:
            safe_url = quote(url, safe=":/?#[]@!$&'*+,;=~%")
            rows.append(f"- [{label}]({safe_url})")
        else:
            rows.append(f"- **{label}**　待确认公开链接。")
    rows.extend(["", f"[Apple App 审核信息字段说明]({APP_REVIEW_URL})", ""])
    return "\n".join(rows)
