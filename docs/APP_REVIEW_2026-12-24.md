# App Review — 2026-12-24

Full code check of `music_app` at commit `1dd40cf` (pending-playlist fix pushed to `main`).

## Snapshot

- **Code size**: ~17,000 lines of Dart across `lib/`
- **Analyzer**: 29 issues (3 warnings, 26 info) — CI rule targets **zero**
- **Tests**: 103 passing, but **services only** — zero widget/provider tests
- **Biggest files**: `music_player_provider.dart` (1806), `library_screen.dart` (1266), `player_screen.dart` (1130)

## Findings

### 1. Analyzer issues (29) — quick wins first
| Issue | Where | Severity |
|---|---|---|
| Dead code: `_startGenreRadio` never referenced | music_player_provider.dart:1325 | warning |
| Unused field `_currentItem` | audio_handler.dart:22 | warning |
| Dead null-aware (`left operand can't be null`) | youtube_service.dart:169 | warning |
| `audio_session` imported but not in pubspec (transitive dep) | main.dart:29 | info — fragile |
| `BuildContext` used across async gap | home_screen.dart:66 | info — real bug risk |
| Deprecated `Color.value` (6×) | theme_provider.dart, home_screen.dart | info |
| Style: curly braces, private types in public API, test naming | various | info |

**Plan**: fix the 3 warnings + declare `audio_session` in pubspec + guard the async-gap
`BuildContext` → gets analyzer to 0 and satisfies the CI rule. Style fixes can follow.

### 2. `music_player_provider.dart` is a god class (1806 lines)
It mixes: playback control, queue management, pending-mix logic, pending-playlist
tracking, download coordination, and audio-handler wiring. Every feature change
touches this file (see the pending-playlist fix).

**Plan**: extract focused units —
- `PendingPlaylistTracker` (arm/mark/threshold/persist — now self-contained logic)
- `QueueManager` (normal queue + pending mix + continuation)
- Keep `MusicPlayerProvider` as the thin facade the UI talks to.

### 3. No widget or provider tests
`test/` contains only service tests. Screens (`home`, `search`, `player`, `library`)
and providers have no coverage; regressions like the pending-playlist bug (state
lived only in memory) are exactly what provider tests would catch.

**Plan**: add provider tests for `MusicPlayerProvider` state transitions
(pending playlist lifecycle, queue continuation, rate-limit pause), then widget
tests for `song_list_tile` and `home_screen` sections.

### 4. Auth is still bypassed in debug
`lib/providers/auth_provider.dart:8` — the only TODO in `lib/`:
`debugBypassAuth` active, Firebase `getIdToken()` not wired (see also
`docs/FIREBASE_AUTH_PENDING.md`).

**Plan**: finish Firebase token flow or gate the bypass behind a build flag.

### 5. Uncommitted feature work in the tree
Native file-share feature (ShareDocumentProvider.kt, `native_file_share.dart`,
`integration_test/user_journey_test.dart`, AndroidManifest changes) sits uncommitted
on `main`. Decide: finish + validate + commit, or stash on a branch.

### 6. Minor
- `lastfm_service.dart:40` doc comment has raw `<...>` (HTML lint)
- `youtube_service.dart:137` unnecessary braces in interpolation
- `android/build/` untracked noise (already documented in AGENTS.md)

## Priority order

1. **Analyzer to zero** (warnings + audio_session + async-gap) — small, unblocks CI rule
2. **Commit or branch the file-share work** — clean tree before refactors
3. **Provider tests** for pending playlist / queue / rate-limit paths
4. **Split `music_player_provider.dart`** (with tests green before + after)
5. **Widget tests** for main screens
6. **Firebase auth** completion
7. Style/deprecation sweep
