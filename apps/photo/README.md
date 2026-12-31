# Jufu

Jufu's iOS build is a bilingual Flutter photo editor. The Android build uses
the separate Flutter project in [`android_app/`](android_app/), which includes
the photo editor and trading interface. The product name is "Jufu" in both
Chinese and English. Static website and iOS legal drafts live in
[`website/`](website/).

The iOS app supports iOS 15.0 and later.

Run `fvm flutter pub get`, `fvm flutter analyze`, and `fvm flutter test` from this directory
for iOS. For Android, run these commands from `android_app/` and build there.

## iOS H5 startup

The main target starts Jufu's photo editor (B) by default. The existing splash,
onboarding and editor preferences apply to B. Only an iOS Debug build with
the following Dart define opens Future Invest (A) before reading editor settings.

```sh
fvm flutter run --debug -d <ios-device-id> --dart-define=JUFU_H5_STARTUP=true
fvm flutter test --no-pub --dart-define=JUFU_H5_STARTUP=true test/h5_startup_test.dart test/stmini_web_host_test.dart
```

Rebuild without the define to return to B. Profile and Release always start
B, even if the define is present. No remote routing or saved switch is used.
The iOS app includes the [STMini plugin](packages/stmini_flutter/UPSTREAM.json)
and [H5 host](lib/stmini_web_host.dart) in Release. Debug and Profile keep
`com.hxw.jufu`, and Release keeps `com.lunelle.lite`.

The host opens `https://h5.futureinvest.id/polymer/h5app/#/` and reports
`com.futureinvest.mt51` to the H5 bridge. It restricts session access to the
home origin and wraps the Alipay, identity and bank pages on that origin.
Native initialization and presentation each have a 10-second timeout.
STMini waits up to 25 seconds for `futrenapp:first-content-ready` before
offering a reload. Startup failures and closing the root page allow manual
retry in A. The frame script test requires Node.js.

## Online privacy policy

The iOS privacy-policy button loads the existing `https://lunelleglobal.com/privacy.html?lang=zh|en` address. Terms of Use keeps its external-browser route, and photo saving keeps its existing native channel. The separate Android project is unchanged.

On an explicit tap, the app requests the actual policy through an ephemeral `URLSession` and displays that response in its own nonpersistent `WKWebView`. First-network authorization is handled by iOS when required by the device and its current permission state. Loading failures offer retry, copy address, and close; failure to present the native page uses the existing Flutter failure message. No startup request or unrelated probe is added.
