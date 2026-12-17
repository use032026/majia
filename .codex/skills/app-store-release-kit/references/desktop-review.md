# Desktop review package

Use this workflow when a user names a project and asks to organize its review materials. Resolve the app's path or `release-kit.yml` identity when its source folder differs from its store name. For example, `TRAFX` resolves to `apps/langpack`.

## Run for one project

In Codex, ask `用 $app-store-release-kit 整理 XJDFX 审核材料到桌面` and replace `XJDFX` with the target project.

From the repository root, pass the project name, package ID, or app path. Use Python 3.9 or later with Pillow for image checks. Generating Word notes from TXT or Markdown also uses `python-docx`. YAML uses PyYAML when available and Ruby on macOS otherwise.

```sh
python3 .codex/skills/app-store-release-kit/scripts/package_review_materials.py TRAFX
python3 .codex/skills/app-store-release-kit/scripts/package_review_materials.py apps/langpack \
  --review-notes /absolute/path/review-notes-en.txt \
  --aab /absolute/path/TRAFX-release.aab \
  --output /absolute/path/new-review-package
```

The default path is `~/Desktop/<app-name>`. If that folder exists, the script uses a new timestamped sibling. An explicit output path must be new. Input and output paths may contain spaces.

## Assemble the materials

1. Reuse the target app's local listing files, platform-specific runtime screenshots, preview specs and QA sheets under `artifacts/`. When listing copy is missing, use the parent skill's listing workflow and the target app's source. When finals are missing and matching real platform captures already exist, use the release-kit preview renderer. Record remaining gaps in the package.
2. The packager uses an explicitly supplied AAB, a matching verified release artifact, or the same app's existing Desktop Android folder. It checks the actual app identity and release evidence. A bundle outside the project's matching verification records goes through local signature validation using JDK tools and Bundletool. Confirm the upload certificate registered in Play Console for those bundles. Select `--aab` when distinct eligible builds remain. The packager uses local inputs and does not run signing, upload or submission workflows.
3. Use Word notes from an explicit user path, `artifacts/release-kit/review-notes-en.docx`, or the matching existing Desktop folder if the document actually identifies the app. The same project path accepts `review-notes-en.txt` or `review-notes-en.md`. Use these names only for copy-ready reviewer text. For a missing note in a Codex run, inspect the app's actual flows and write an English note with an actionable test path, login or demo requirements, and relevant online services. Pass the note with `--review-notes`. Treat internal QA drafts as evidence and leave out credentials, internal paths, and prior review claims.
4. Apply the documents skill when creating or editing a Word note. Render and visually check the final `回复.docx`. Check the contact and links in the Chinese guide against the project manifest. Availability of a URL or a live review flow needs independent evidence.
5. Review `材料核对.md` and the delivered folders. Give the user the actual output path and any missing or unverified items. The workflow excludes demonstration videos and keeps any existing review folder intact.

```text
<app-name>/
├── iOS/
│   ├── app-store-listing/
│   ├── app-store-previews/{final,source,qa}/
│   ├── 回复.docx
│   └── App审核信息填写说明.md
├── Android/
│   ├── <verified-build>.aab
│   └── google-play-listing/{final,source,qa}/
└── 材料核对.md
```
