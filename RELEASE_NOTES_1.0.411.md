# Bisho IDE 1.0.411 — Visual Builder Integration

## Visual builder reliability

- Palette selections can add widgets as children of the currently selected compatible container.
- Visual event edits are reflected in the generated Flutter source.
- Generated visual-builder source is synchronized into a separate editor tab rather than overwriting the user's previously open source file.
- Run and Build APK actions export the current visual design before invoking the Flutter preview/build pipeline.
- Exported projects are stored in a separate project folder; the active project root is switched only after the generated files have been written successfully.
- Flutter APK actions are restricted to generated Dart/Flutter projects so non-Flutter targets are not incorrectly sent to the Flutter APK builder.

## Validation

The following GitHub Actions checks passed on commit `d377eb46809de532e5d32347bbd56957cdc86ad3`:

- Mobile Designer and Editor Layout Validation
- Runtime Pack App Validation (No APK Build), including Dart analysis, Flutter tests, Android NDK verification, and Android Kotlin unit tests.

The release workflow reuses the previously verified PRoot artifact; this change does not modify or rebuild PRoot, language engines, or runtime packs.
