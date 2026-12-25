# music_app — Build Environment & Conventions

## Toolchain (PINNED — do not "upgrade" without asking)

| Tool | Version | Notes |
|------|---------|-------|
| Flutter SDK | **3.29.3** | Use `~/development/flutter-3.29.3/bin` — NOT the default `~/development/flutter` |
| Gradle | 8.14 | via wrapper (`android/gradle/wrapper/gradle-wrapper.properties`) |
| Android Gradle Plugin | 8.11.1 | pinned in `android/settings.gradle.kts` |
| Java | 1.8 system default | Gradle picks its own JDK; don't force JAVA_HOME |
| Dart SDK constraint | >=3.0.0 <4.0.0 | |
| App version | 0.1.0+1 | `pubspec.yaml` |

### ⚠️ Flutter version trap
The default `~/development/flutter` is **3.50.4**, which requires Gradle ≥ 9.3.1.
This project pins Gradle 8.14 + AGP 8.11.1, so building with the default Flutter fails with:
`Your project's Gradle version (8.14.0) is lower than Flutter's minimum supported version of 9.3.1`

**Always build with the older SDK:**
```bash
export PATH="$HOME/development/flutter-3.29.3/bin:$PATH"
```

## Build & Run

```bash
export PATH="$HOME/development/flutter-3.29.3/bin:$PATH"
cd ~/Projects/music_app
flutter run -d emulator-5554 --debug
```

- Emulator: `emulator-5554` (Android, API 35 / sdk=35)
- `flutter analyze` works with either SDK, but use the pinned one for consistency.

## Android SDK config (deliberate, don't change)
- `compileSdk = 36` — required by okhttp-android 5.4.0 (Flutter 3.29 default is 35)
- `minSdk = 24` — above Flutter's migration range; satisfies Firebase Auth (needs 23+)

## Testing on device (no manual interaction needed)
- UI inspection: `adb -s emulator-5554 exec-out uiautomator dump /dev/tty` → parse `content-desc` attributes
- Audio focus / playback verification: `adb -s emulator-5554 shell "dumpsys audio" | grep -E "requestAudioFocus|abandonAudioFocus"`
  - Each `abandon → request` gap ≈ one full track played; gap duration ≈ song length
- Media session state: `adb -s emulator-5554 shell "dumpsys media_session"`
- Long playback tests: poll every ~2 min with `sleep 115` between checks

## Known quirks
- `android/build/` is untracked build output — ignore it in `git status`
- Auth is bypassed in debug via `debugBypassAuth` in `lib/providers/auth_provider.dart` (temporary, for testing)
- YouTube playback runs through a WebView (`lib/services/youtube_web_player.dart`); completion is reported via playback state 0, and position/duration can be stale right after a track switch
- Rate limiting: YouTube suggestions can hit `YouTubeRateLimitException`; the app pauses on rate limit

## CI/CD check (always — BEFORE committing)
- Before committing, ALWAYS validate locally so we never push changes that break CI/CD:
  - CI (tests): run `flutter analyze` (zero issues) and `flutter test` (all passing) before every commit.
  - CD (deploy): avoid changes that produce deploy problems — previous commits were fixes for CD issues; do not re-send changes that cause them. If a change touches build/deploy-sensitive files (pubspec.yaml, android/ config, gradle, native code), verify the app builds and runs on the emulator before committing.
- Goal: no commit should ever need a follow-up "fix CI/CD" commit.

## Full code reviews — save the plan
- After a full code check / app review, ALWAYS save the findings and improvement plan as a dated doc in `docs/` (e.g. `docs/APP_REVIEW_YYYY-MM-DD.md`) — never leave it only in chat.
- Also save a one-line pointer in project memory so the next session can find it.
