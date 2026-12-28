# ReaderEdit

ReaderEdit is an offline-first Flutter workspace for writing, reading, and revising novels in Chinese or English. It has no account system, backend, analytics, advertising, or cloud sync.

## Features

- Create local novels and chapters.
- Import UTF-8 or UTF-16 TXT/Markdown manuscripts through the system file picker.
- Split common Chinese and Markdown chapter headings automatically.
- Read a chapter and switch directly into editing without copying the text elsewhere.
- Run an optional reader-perspective revision pass using Clear, Dragging, and Lost signals.
- Preserve frozen originals, before/after changes, reader notes, and completion checks.
- Store all workspace data locally with atomic snapshots and backup recovery.
- Switch between Simplified Chinese and English, with light and dark appearance support.

## Platform baseline

- Flutter 3.47.7 / Dart 3.13.5
- Xcode 27 or newer for iOS builds
- iOS 15 or newer
- Android 7.0 / API 24 or newer

## Run locally

```bash
fvm flutter pub get
fvm flutter run
```

## Launch and first run

- iOS uses a native, appearance-aware book mark and ReaderEdit wordmark before Flutter draws its first frame.
- Android uses the same book mark, with native Android 12+ splash resources and a matching fallback for older versions.
- New workspaces open a three-step Chinese/English tour. Users may skip or complete it; the choice is stored locally and survives clearing manuscript data.
- Existing saved workspaces bypass the first-run tour. Settings → Quick tour replays it without resetting work or completion.
- If saving completion fails, onboarding remains visible and can be retried. No artificial startup delay is added.

## Online privacy policy

Settings is a full page. Its Privacy policy entry opens an embedded web page.
The app does not include a production privacy URL yet. With no configured URL,
that page shows a localized unpublished state without making a web request.

Set these build-time values once the HTML policy is hosted:

- `READEREDIT_PRIVACY_URL_ZH`: Chinese HTTPS policy URL.
- `READEREDIT_PRIVACY_URL_EN`: English HTTPS policy URL.
- `READEREDIT_PRIVACY_URL`: optional shared fallback if a localized URL is absent.

Pass values through Flutter's `--dart-define` options when running or packaging.
No sample website is used as a fallback. The privacy page loads online content
only when opened; novel and revision data continue to stay on the device.

## Validation

```bash
fvm dart format --output=none --set-exit-if-changed lib test
fvm flutter analyze
fvm flutter test
fvm flutter build apk --debug
fvm flutter build ipa --release --no-codesign
```

The latest local quality gate passed formatting, analysis, 29 tests, an Android debug build, and an unsigned iOS archive. See [the evidence register](docs/release/EVIDENCE_REGISTER.md) for exact evidence boundaries.

## Release status

The MVP is implemented, but the App Store candidate remains blocked on production identifiers, distribution signing, public privacy/support URLs, current screenshots, App Store Connect metadata, and physical-device validation. No App Store upload or submission has been performed.

- [Product brief](docs/product/PRODUCT_BRIEF.md)
- [Functional review](docs/release/FUNCTIONAL_REVIEW.md)
- [Differentiation report](docs/product/DIFFERENTIATION.md)
- [App Store preflight](docs/release/APP_STORE_PREFLIGHT.md)
