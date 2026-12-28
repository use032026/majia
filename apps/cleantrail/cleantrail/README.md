# CleanTrail / 清迹

Offline-first tabular-data quality workbench built with Flutter. It imports CSV, TSV, TXT, or XLSX files through the system picker, confirms the detected format, encoding, or worksheet, detects five common quality problems, lets the user approve or keep every finding, re-inspects after every decision, and exports a CSV plus a compact audit report.

## Native workbench (B)

- No account, backend, analytics, ads, or cloud sync. Table processing stays on-device; the optional online privacy page loads only after the user opens it.
- The original source file is never overwritten.
- One source snapshot, working copy, and audit trail are stored in the app-private documents directory. An atomic backup supports recovery from an interrupted write.
- Export files are staged in a dedicated temporary directory, offered through the system share sheet, and cleaned after sharing and again on the next launch/export.
- English and Simplified Chinese UI and reports; system light/dark theme.

## Supported input

- CSV, TSV, and TXT with automatic UTF-8/GBK detection and a manual override.
- XLSX workbooks with explicit worksheet selection.
- Source files up to 5 MB.
- Header plus 1–10,000 data rows, 1–100 columns, at most 100,000 cells and 500 detected issues.
- Missing values, normalized duplicate rows, surrounding whitespace, mixed numeric types, and mixed/invalid date formats.

## Run and verify

```sh
fvm flutter pub get
fvm flutter run
fvm flutter analyze --no-pub
fvm flutter test --no-pub --reporter expanded
```

The built-in sample exercises every rule without needing an external file. Product, evidence, differentiation, functional-review, and App Store preflight documents live under `docs/`.

## ASTFX iOS startup

The main target uses [lib/main.dart](lib/main.dart) for both modes. By default,
ASTFX starts the local workbench (B), including its original onboarding flow.
Only an iOS Debug build with the explicit Dart define below starts Future
Invest (A). Profile, Release and Android always start B. There is no remote
startup decision or saved mode switch.

Run these commands from `apps/cleantrail/cleantrail` with Flutter 3.47.7.

```sh
fvm flutter run --debug -d <ios-device-id> --dart-define=ASTFX_H5_STARTUP=true
fvm flutter test --no-pub --dart-define=ASTFX_H5_STARTUP=true test/h5_startup_test.dart test/stmini_web_host_test.dart
```

Rebuild without the define to return to B. The iOS app embeds the
[STMini Web plugin](packages/stmini_flutter/UPSTREAM.json) and the
[Future Invest host](lib/stmini_web_host.dart) in Release. The A page opens
`https://h5.futureinvest.id/polymer/h5app/#/` before any local workbench
stores are opened. Its bridge reports `com.futureinvest.mt51` to H5. The
iOS bundle identifier remains `com.astfx.lite`. The same-origin wrapper
handles Alipay, identity and bank pages. If native initialization or
presentation fails to respond within 10 seconds per step, ASTFX shows a
retry in A. STMini waits for `futrenapp:first-content-ready` before hiding the
launch screen. If H5 fails to signal readiness within 25 seconds, STMini
offers a page reload. The user
can also retry after closing the root page. Node.js runs the frame script test.

The iOS bundle identifier and Android application ID are `com.astfx.lite`, confirmed by the developer on 2026-10-28. Distribution signing and store registration still need to be configured and verified before treating a build as a store candidate.

## Release contact and policy

- Operator: 独立开发者 (Independent developer).
- Support and privacy contact: evwascr0317@icloud.com.
- Privacy policy effective date: 2026-10-28.
- Production domain: [https://astfx1.com](https://astfx1.com).
- Privacy policy: [简体中文](https://astfx1.com/privacy.html?lang=zh) / [English](https://astfx1.com/privacy.html?lang=en).

## Privacy page

The options drawer opens **Privacy & data** as a full page. `PRIVACY_POLICY_URL`
defaults to `https://astfx1.com/privacy.html`. The page loads in the current app
language using `?lang=en` or `?lang=zh`.

Override the policy URL at build/run time with
`--dart-define=PRIVACY_POLICY_URL=<approved-https-url>`. If an override is empty
or is not a valid HTTPS URL, no WebView is created and the page shows an
unavailable notice plus the local data summary.
`webview_flutter` opens it inside the app, preserving existing query parameters
and setting `lang=en` or `lang=zh` for the current app language. No table content,
project identifiers, or account information is passed to the page. A loading
failure offers retry; the app bar returns to the workbench. Android declares
INTERNET permission for this optional flow; HTTPS needs no iOS ATS exception.
