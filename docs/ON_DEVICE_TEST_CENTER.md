# Bisho IDE — On-device Test Center

The 1.0.410 application includes an in-app test center available from the home tools dashboard, navigation drawer, and workspace menu.

## Safe local checks

The center runs device-side smoke checks for Android/Flutter startup, application support storage, temporary-file read/write and cleanup, SharedPreferences round-trip, bundled Cairo font loading, editor text serialization, nested visual-designer JSON serialization, and local preview URL parsing.

The report shows individual pass/fail results and elapsed time. The last run is saved in app preferences. Failed checks can be rerun independently.

## Explicitly out-of-scope checks

Android Instrumentation, real language-server behavior, SAF access to user-selected locations, and APK build/signing are not marked as passed by these local smoke checks. They require their respective runtime, user permission, or build environment and remain separate validation tasks.

## Safety

The local suite does not invoke ADB, Gradle, PRoot, language package installers, or mutate project files. Temporary test files are removed after the read/write probe.
