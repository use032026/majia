#!/usr/bin/env python3
"""Assemble one app's local review materials into a new desktop folder."""

from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit

from review_desktop_assets import collect_assets
from review_desktop_bundle import collect_aab
from review_desktop_documents import collect_review_documents
from scaffold_release_kit import pubspec_name


REPO_ROOT = Path(__file__).resolve().parents[4]
DESKTOP = Path.home() / 'Desktop'
IMAGE_SUFFIXES = {'.png', '.jpg', '.jpeg'}


def mappings(value: object) -> dict:
    return value if isinstance(value, dict) else {}


def string(value: object) -> str | None:
    return value.strip() if isinstance(value, str) and value.strip() else None


def app_root(path: Path) -> bool:
    return (path / 'release-kit.yml').is_file() or (
        (path / 'pubspec.yaml').is_file() and any((path / platform).is_dir() for platform in ('ios', 'android'))
    )


def load_manifests(roots: list[Path]) -> tuple[dict[Path, dict], dict[Path, str]]:
    files = [root / 'release-kit.yml' for root in roots if (root / 'release-kit.yml').is_file()]
    if not files:
        return {}, {}
    try:
        import yaml
    except ImportError:
        # macOS supplies Ruby and Psych. Keep Python-only installs working with PyYAML.
        parser = '''
          ARGV.each do |file|
            begin
              value = YAML.safe_load(File.read(file), permitted_classes: [Date, Time], aliases: true)
              puts JSON.generate([file, value, nil])
            rescue StandardError => e
              puts JSON.generate([file, nil, e.class.to_s])
            end
          end
        '''
        try:
            process = subprocess.run(
                ['ruby', '-ryaml', '-rdate', '-rjson', '-e', parser, *map(str, files)],
                capture_output=True, text=True, check=True,
            )
        except (FileNotFoundError, subprocess.CalledProcessError) as error:
            raise ValueError('读取 release-kit.yml 需要 macOS 自带的 Ruby，或在 Python 环境安装 PyYAML。') from error
        results = [json.loads(line) for line in process.stdout.splitlines()]
    else:
        results = []
        for file in files:
            try:
                results.append((str(file), yaml.safe_load(file.read_text(encoding='utf-8')), None))
            except (OSError, ValueError, yaml.YAMLError) as error:
                results.append((str(file), None, type(error).__name__))
    manifests, invalid = {}, {}
    for filename, value, error in results:
        root = Path(filename).parent
        if error or not isinstance(value, dict):
            invalid[root] = error or 'expected a YAML mapping'
        else:
            manifests[root] = value
    return manifests, invalid


def resolve_project(project: str) -> tuple[Path, dict]:
    supplied = Path(project).expanduser()
    for path in (supplied, REPO_ROOT / supplied, REPO_ROOT / 'apps' / supplied):
        if not path.is_dir():
            continue
        if not app_root(path):
            nested = [child for child in path.iterdir() if child.is_dir() and app_root(child)]
            if len(nested) != 1:
                continue
            path = nested[0]
        root = path.resolve()
        manifests, invalid = load_manifests([root])
        if root in invalid:
            raise ValueError(f'{root / "release-kit.yml"} 无法解析（{invalid[root]}）。')
        return root, manifests.get(root, {})

    apps = REPO_ROOT / 'apps'
    roots = sorted({p.resolve() for pattern in ('*', '*/*') for p in apps.glob(pattern) if p.is_dir() and app_root(p)})
    manifests, _ = load_manifests(roots)
    query = project.casefold()
    matches = []
    for root in roots:
        identity = mappings(manifests.get(root, {}).get('identity'))
        aliases = [root.name, pubspec_name(root), identity.get('app_name'), identity.get('bundle_id'), identity.get('android_package')]
        if any(query == alias.casefold() for alias in aliases if isinstance(alias, str)):
            matches.append(root)
    if len(matches) != 1:
        candidates = '\n'.join(f'  {root}' for root in matches)
        raise ValueError(f'项目名称有多个匹配，请使用明确路径。\n{candidates}' if matches else f'找不到项目 {project!r}，请使用项目目录或 release-kit.yml 中的名称。')
    root = matches[0]
    return root, manifests.get(root, {})


def read(path: Path) -> str:
    return path.read_text(encoding='utf-8') if path.is_file() else ''


def first_match(pattern: str, text: str) -> str | None:
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1) if match else None


def identity_for(root: Path, manifest: dict) -> tuple[str, str | None, str | None, str | None]:
    identity = mappings(manifest.get('identity'))
    app_name = string(identity.get('app_name')) or pubspec_name(root)
    if not app_name or app_name in {'.', '..'} or re.search(r'[/\\:\x00-\x1f]', app_name):
        raise ValueError('项目显示名不能用作桌面目录，请先核对 release-kit.yml 中的 identity.app_name。')
    project = read(root / 'ios/Runner.xcodeproj/project.pbxproj')
    ios_ids = {value for value in re.findall(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([\w.-]+)"?\s*;', project)
               if not value.endswith(('.RunnerTests', '.RunnerUITests'))}
    gradle = root / 'android/app/build.gradle.kts'
    if not gradle.is_file():
        gradle = gradle.with_suffix('')
    source_android = first_match(r'\bapplicationId\s*(?:=\s*)?["\']([\w.-]+)["\']', read(gradle))
    package_id = string(identity.get('android_package')) or source_android
    if source_android and package_id != source_android:
        raise ValueError(f'release-kit.yml 的 Android 包名 {package_id} 与工程 {source_android} 不一致。')
    bundle_id = string(identity.get('bundle_id'))
    if bundle_id and ios_ids and bundle_id not in ios_ids:
        raise ValueError(f'release-kit.yml 的 iOS Bundle ID {bundle_id} 与工程配置不一致。')
    if not bundle_id and len(ios_ids) == 1:
        bundle_id = next(iter(ios_ids))
    version = string(identity.get('version')) or first_match(r'^version:\s*["\']?([^\s#"\']+)', read(root / 'pubspec.yaml'))
    return app_name, bundle_id, package_id, version


def public_url(value: object) -> str | None:
    url = string(value)
    if url and not any(char.isspace() or char in '<>\\()' for char in url):
        try:
            parsed = urlsplit(url)
        except ValueError:
            return None
        if parsed.scheme == 'https' and parsed.hostname and not parsed.username and not parsed.password:
            return url
    return None


def review_urls(manifest: dict) -> tuple[str | None, str | None, str | None]:
    contact = mappings(manifest.get('contact'))
    privacy = mappings(manifest.get('privacy'))
    website = mappings(manifest.get('website'))
    policy_urls = mappings(privacy.get('policy_urls'))
    domain = string(contact.get('production_domain'))
    if domain and re.fullmatch(r'[\w.-]+\.[A-Za-z]{2,}', domain):
        domain = 'https://' + domain
    support = public_url(contact.get('support_url')) or public_url(website.get('support')) or public_url(domain)
    en = public_url(contact.get('privacy_url_en')) or public_url(policy_urls.get('en'))
    zh = public_url(contact.get('privacy_url_zh')) or public_url(policy_urls.get('zh-Hans')) or public_url(policy_urls.get('zh'))
    return support, en, zh


def reserve_destination(parent: Path, app_name: str, requested: Path | None) -> Path:
    if requested:
        requested.mkdir()
        return requested
    date = datetime.now().astimezone().strftime('%Y%m%d-%H%M%S')
    for number in range(1000):
        name = app_name if number == 0 else f'{app_name}-审核材料-{date}'
        if number > 1:
            name += f'-{number}'
        path = parent / name
        try:
            path.mkdir()
            return path
        except FileExistsError:
            continue
    raise ValueError('无法为新的审核材料目录分配可用名称。')


def write_report(output: Path, app_name: str, root: Path, bundle_id: str | None, package_id: str | None,
                 version: str | None, aab: Path | None, notes: list[str]) -> None:
    lines = [f'# {app_name} 审核材料核对', '', f'- 项目目录 `{root}`']
    for label, value in (('iOS Bundle ID', bundle_id), ('Android 包名', package_id), ('项目版本', version)):
        if value:
            lines.append(f'- {label} `{value}`')
    for label, relative in (('App Store', 'iOS/app-store-previews/final'), ('Google Play', 'Android/google-play-listing/final')):
        files = [file for file in (output / relative).rglob('*') if file.is_file() and file.suffix.lower() in IMAGE_SUFFIXES]
        counts = Counter('宣传图' if file.name.startswith('feature-graphic') else '截图' for file in files)
        summary = '，'.join(f'{count} 张{kind}' for kind, count in sorted(counts.items()))
        lines.append(f'- {label} 成品 {summary or "待补"}')
    if aab:
        digest = hashlib.sha256()
        with aab.open('rb') as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(block)
        lines.append(f'- Android AAB `{aab.name}`，SHA-256 `{digest.hexdigest()}`')
    if notes:
        lines.extend(['', '## 待补或需核对', '', *(f'- {note}' for note in notes)])
    (output / '材料核对.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def package(project: str, destination: Path | None, notes: Path | None, explicit_aab: Path | None) -> tuple[Path, list[str]]:
    root, manifest = resolve_project(project)
    app_name, bundle_id, package_id, version = identity_for(root, manifest)
    support, privacy_en, privacy_zh = review_urls(manifest)
    parent = destination.parent if destination else DESKTOP.resolve()
    if any(directory.exists() and directory.samefile(root) for directory in (parent, *parent.parents)):
        raise ValueError('请为桌面审核包指定项目目录之外的位置。')
    existing_desktop = DESKTOP / app_name
    desktop_ios = existing_desktop / 'iOS'
    desktop_android = existing_desktop / 'Android'
    desktop_notes = desktop_ios / '回复.docx'
    prepared = root / 'artifacts/release-kit'
    if (notes is None and not any((prepared / f'review-notes-en.{suffix}').is_file() for suffix in ('docx', 'txt', 'md'))
            and desktop_notes.is_file() and not any(path.is_symlink() for path in (existing_desktop, desktop_ios, desktop_notes))):
        notes = desktop_notes
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.review-materials-', dir=parent) as temporary:
        staged = Path(temporary) / 'package'
        (staged / 'iOS').mkdir(parents=True)
        (staged / 'Android').mkdir()
        findings = collect_assets(root, staged, app_name)
        fallback = desktop_android if not any(path.is_symlink() for path in (existing_desktop, desktop_android)) else None
        aab, aab_notes = collect_aab(root, staged / 'Android', package_id, explicit_aab, version, fallback_dir=fallback)
        findings.extend(aab_notes)
        findings.extend(collect_review_documents(root, staged / 'iOS', app_name, bundle_id,
                                                notes=notes, support_url=support,
                                                privacy_en=privacy_en, privacy_zh=privacy_zh))
        write_report(staged, app_name, root, bundle_id, package_id, version, aab, findings)
        installed = reserve_destination(parent, app_name, destination)
        try:
            staged.replace(installed)
        except OSError:
            # Only remove the empty reservation we created.
            try:
                installed.rmdir()
            except OSError:
                pass
            raise
    return installed, findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', help='项目目录、项目显示名或包名')
    parser.add_argument('--output', type=Path, help='新的输出目录，默认放在桌面')
    parser.add_argument('--review-notes', type=Path, help='已准备的英文审核说明 DOCX、TXT 或 Markdown')
    parser.add_argument('--aab', type=Path, help='指定已有 Android 签名 AAB')
    arguments = parser.parse_args()
    try:
        destination = arguments.output.expanduser().absolute() if arguments.output else None
        if destination and (destination.exists() or destination.is_symlink()):
            raise ValueError(f'输出目录已存在，请指定新目录或使用默认桌面目录：{destination}')
        if destination:
            destination = destination.parent.resolve() / destination.name
        path, findings = package(arguments.project, destination, arguments.review_notes, arguments.aab)
    except (OSError, ValueError) as error:
        print(f'整理审核材料失败：{error}', file=sys.stderr)
        return 1
    print(path)
    if findings:
        print(f'有 {len(findings)} 项待补或需核对，详见 材料核对.md。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
