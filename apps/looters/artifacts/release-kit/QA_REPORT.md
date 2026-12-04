# Store Release Kit QA

Target: `/Users/starburst/majia/apps/looters`

Result: PASS — 0 error(s), 0 warning(s), 17 passed check(s)

## Findings

- **PASS** `description.limit`: Shared description is 1370/4000 characters — `/Users/starburst/majia/apps/looters/artifacts/app-store-listing/description-en.txt`
- **PASS** `keywords.limit`: Apple keywords use 86/100 UTF-8 bytes — `/Users/starburst/majia/apps/looters/artifacts/app-store-listing/keywords-en.txt`
- **PASS** `play_short_description.limit`: Google Play short description is 70/80 characters — `/Users/starburst/majia/apps/looters/artifacts/google-play-listing/short-description-en.txt`
- **PASS** `website.locale_content`: index.html contains complete en content — `/Users/starburst/majia/apps/looters/website/index.html`
- **PASS** `website.locale_content`: index.html contains complete zh content — `/Users/starburst/majia/apps/looters/website/index.html`
- **PASS** `website.locale_content`: privacy.html contains complete en content — `/Users/starburst/majia/apps/looters/website/privacy.html`
- **PASS** `website.locale_content`: privacy.html contains complete zh content — `/Users/starburst/majia/apps/looters/website/privacy.html`
- **PASS** `app_store_screenshots.iphone_required`: Found 3 accepted iPhone screenshot(s)
- **PASS** `app_store_screenshots.ipad_required`: Found 1 accepted iPad screenshot(s)
- **PASS** `app_store_screenshots.group`: 3 App Store screenshot(s) at 1206x2622
- **PASS** `app_store_screenshots.group`: 1 App Store screenshot(s) at 2064x2752
- **PASS** `play_feature.valid`: Feature graphic is 1024x500 RGB — `/Users/starburst/majia/apps/looters/artifacts/google-play-listing/final/feature-graphic-en.png`
- **PASS** `play_feature.valid`: Feature graphic is 1024x500 RGB — `/Users/starburst/majia/apps/looters/artifacts/google-play-listing/final/feature-graphic-zh.png`
- **PASS** `play_screenshots.group_count`: en-US/phone has 4/8 screenshots
- **PASS** `play_screenshots.recommended`: en-US/phone meets the four high-resolution 9:16 or 16:9 recommendation
- **PASS** `play_screenshots.group_count`: zh-CN/phone has 4/8 screenshots
- **PASS** `play_screenshots.recommended`: zh-CN/phone meets the four high-resolution 9:16 or 16:9 recommendation

Passing this report does not prove runtime capture platform or authenticity, visual quality, public hosting, legal review, App Store Connect or Play Console upload, processing, TestFlight or Play testing availability, submission, review, or device behavior.

## Runtime and browser review

- The existing App Store captures use the PJRFX debug app from before the bundle ID migration on iPhone 17 Pro and 13-inch iPad Pro (M5) simulators running iOS 27.2. The phone scenes show pace, recovery choices, and the combined records view. The tablet scene shows pace and recent changes. The sample goal, amounts, and notes are fictional.
- Visually reviewed the four final App Store images. The iPhone outputs are 1206 × 2622 RGB and the iPad output is 2064 × 2752 RGB. The recovery title fits in full, and the iPad system date is in English.
- In Chromium, both website pages were checked in English and Simplified Chinese at 320, 390, and 1440 CSS pixels. Verified language fallback, explicit URL overrides, persisted preference, page titles and descriptions, in-site links, and correct locale-specific hero images. Reviewed the desktop and mobile layouts in both languages.
- Both languages show the confirmed independent-developer operator and working `mailto:juhuhu07@icloud.com` links. The privacy page uses `2026-12-04` as the effective date, rendered in each language.
- The existing Google Play screenshots show the PJRFX debug app from before the application ID migration on a Pixel 7 emulator running Android 15. Both languages show pace, recovery choices, records, and settings. The example goals and values are fictional. All eight final phone images are 1080 × 1920 RGB. Both PJRFX feature graphics are 1024 × 500 RGB. The two contact sheets were reviewed for legibility, current branding and correct locales.
- The Android capture build used an isolated project copy. The pinned Flutter SDK requires at least Gradle 8.14, while the repository wrapper uses 8.12. For this debug run, Flutter's build dependency validation was skipped and the engine JAR came from a temporary local Maven repository after matching the official GCS object's MD5. Production Android build compatibility remains to be verified.

## Application identity check on 2026-12-04

- The iOS Debug build launched on iPhone 18 Pro Max (iOS 27.2). The installed Info.plist reported `com.pgrfx.lite` and `PJRFX`. The previous app and the new build have separate simulator data containers.
- The Android Debug APK reported package `com.pgrfx.lite`, label `PJRFX`, and launcher `com.pgrfx.lite.MainActivity`. It cold-started on a Pixel 7 emulator (Android 15) and displayed the goal-creation screen. This isolated Debug build used the same Gradle validation override and verified local engine as the screenshot build.

## Official privacy policy check on 2026-12-04

- Both URLs returned HTTPS 200 on the development Mac without redirects. The deployed policy and language script matched the repository pages. [English](https://pgrfx1.com/privacy.html?lang=en) · [Simplified Chinese](https://pgrfx1.com/privacy.html?lang=zh)
- In the iPhone 17 Pro simulator (iOS 27.2), tapping the entry in Settings opened Safari and rendered the corresponding English or Simplified Chinese page.
- In the Pixel 7 emulator (Android 15), the same Settings action handed both exact localized URLs to Chrome. Chrome displayed its first-run screen, so this run establishes the browser handoff.
- Flutter analysis passed and all 51 tests passed. The privacy tests cover both URLs, the external launch mode, screen-reader activation, browser launch failure, repeat taps, large-text offline reading, and failures arriving after Settings loses focus.
