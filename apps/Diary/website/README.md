# DIAFX website and privacy policy

These static pages cover the DIAFX 1.0.0 mobile app. The independent developer is the operator. Product support and privacy questions go to [tranthidong9905@icloud.com](mailto:tranthidong9905@icloud.com). The policy effective date is 2026-12-19.

## Preview

Open `index.html` and `privacy.html` directly, or serve this directory on the loopback interface with `python3 -m http.server 8765 --bind 127.0.0.1`. Check both pages at `?lang=en` and `?lang=zh`. Explicit URL language takes priority over the saved choice, then the browser language. English is the fallback. Each switch updates the visible text, screenshots, document language, page title, description, Open Graph text and local page links.

The browser stores only the manual language choice under the existing `echopage-site-language` key. This site does not load third-party assets, send analytics or read the app’s journal. Its email links open the visitor’s mail client.

## Content and assets

- `index.html` contains the product overview, a fictional exchange between two diary dates, in-app screenshots and a support link.
- `privacy.html` describes on-device storage and deletion, system backups, clipboard copies, website hosting and support messages in English and Simplified Chinese.
- `assets/app-icon.png` is the app icon. The localized `assets/screen-*.png` files show the Now, Revisit and entry detail views using sample entries. English versions have an `-en` suffix.
- `site.js` and `styles.css` are shared by both pages. No build or CDN is needed.

## Publication status

The app opens the [English policy](https://www.diafx1.com/privacy.html?lang=en) or [Simplified Chinese policy](https://www.diafx1.com/privacy.html?lang=zh) in the device browser from onboarding and Settings. The [support page](https://www.diafx1.com/#support) lists the developer’s contact address. Before submission, confirm hosting and support-email retention practices and review the policy translations against the final builds and store disclosures. Legal review remains pending.
