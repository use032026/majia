# TripCost artwork

`branding/tripcost_app_icon_v1.png` is the original 1024 × 1024 TripCost icon.
The iOS asset catalog, Android launcher resources, website, and Google Play
listing use the original platform-specific copies checked into the repository.

The following assets do not change the startup state or routing logic:

- `branding/launch_mark.png`: Flutter startup mark.
- `onboarding/scan_price.png`: scan-prices onboarding illustration.
- `onboarding/compare_payments.png`: payment-comparison illustration.
- `onboarding/track_budget.png`: trip-budget illustration.

The native iOS launch mark is stored separately as light/dark 1x, 2x, and 3x
files under `ios/Runner/Assets.xcassets/LaunchImage.imageset`. Keep its visible
size at 96 points and preserve transparent padding so the native screen and
Flutter first frame remain aligned.
