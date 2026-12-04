# PJRFX release-kit open items

The bilingual product and privacy pages are ready for local review. Publisher
details and the official privacy-policy addresses are recorded in `release-kit.yml`.

## Website and store URLs

- Confirm the public Support URL for the store listings.

## Production readiness facts outside this material-generation run

- Use `com.pgrfx.lite` for the production app records and verify the signed packages against those records.
- Complete name, trademark, icon, and domain rights review for PJRFX.
- Verify that the signed release opens the policy in the external browser in English and Simplified Chinese and shows the matching built-in policy if browser launch fails.
- Review the final signed build's Xcode Privacy Report and complete the matching App Store Connect privacy answers.
- Review the final Android App Bundle, complete the matching Google Play Data safety answers, and confirm target audience, content rating, category, tags, pricing, countries, and account/contact details in Play Console.
- Verify the production Android build against the pinned Flutter SDK's Gradle requirements. The store screenshots used an isolated debug build documented in `QA_REPORT.md`.
- Recheck age rating, category, price, launch regions, mainland China requirements, and all localized metadata in App Store Connect.
- Obtain legal review of the product-specific privacy-policy draft where required.

## Evidence boundaries

- The App Store screenshots show PJRFX on iPhone 17 Pro and 13-inch iPad Pro (M5) simulators running iOS 27.2. The goal, amounts, and notes are fictional.
- The Google Play screenshots show PJRFX on a Pixel 7 emulator running Android 15 with fictional English and Chinese goals and values. The feature graphics use localized PJRFX branding.
- The product page uses PJRFX simulator captures in English and Simplified Chinese.
- `QA_REPORT.md` records the local checks. Complete signed-build, device, public-site, and store-console checks as part of the release process.
