# PJRFX

PJRFX is an offline-first Flutter savings planner for one focus goal. It records manual saved, withdrawn, and skipped events; compares planned and actual pace; offers transparent recovery choices; and preserves an append-only plan timeline. It does not use accounts, connect to banks, move money, or provide financial advice.

## Local development

The project is pinned to Flutter 3.47.7 through FVM. iOS builds use Xcode 27 or newer.

The iOS deployment target is 15.0 or later. `ITSAppUsesNonExemptEncryption` is set to the boolean `NO` value in the Runner plist.

```sh
fvm flutter pub get
fvm flutter test
fvm flutter analyze
fvm flutter run
```

## Current status

- Product differentiation: passed (`4.0 / 5`).
- Functional review: passed with no open P0/P1.
- Automated checks: formatting, analysis, 29 tests, Android debug build, and iOS unsigned archive passed.
- Release identity: iOS and Android both use `com.pgrfx.lite`.
- App Store preflight: pending a public support URL, distribution signing, trademark and name clearance, and App Store Connect setup.
- Upload: not performed.

See [the product brief](docs/product/PRODUCT_BRIEF.md), [functional review](docs/release/FUNCTIONAL_REVIEW.md), [App Store preflight](docs/release/APP_STORE_PREFLIGHT.md), and [evidence register](docs/release/EVIDENCE_REGISTER.md).

## Online privacy policy

In Settings, **Privacy policy** opens the official HTTPS page in the external browser using the selected app language. If the browser cannot be launched, the built-in policy opens in the selected language and can be read offline. An open browser handles any later network errors.

The official addresses are the build defaults. `PACEJAR_PRIVACY_POLICY_URL` can override the base HTTPS address. Both URLs returned HTTPS 200 over the development Mac network. [English](https://pgrfx1.com/privacy.html?lang=en) · [简体中文](https://pgrfx1.com/privacy.html?lang=zh)
