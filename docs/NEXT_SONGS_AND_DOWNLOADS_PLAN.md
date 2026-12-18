# Next Songs and On-Device Downloads — Implementation Plan

Status: implemented — awaiting review

Review baseline: `83d0421547a8d12f3251b319c9b131000057c1e9`

The baseline is the `develop` commit immediately before this plan was added.
Review the implementation with:

```bash
git diff 83d0421547a8d12f3251b319c9b131000057c1e9..develop
git log --oneline 83d0421547a8d12f3251b319c9b131000057c1e9..develop
```

## How to use this checklist

- Every implementation step is a checkbox. Change `- [x]` to `- [x]` only after the change is implemented and verified.
- Include task IDs (for example `T1.4`) in commits and in the final implementation notes.
- Add a short verification line under a task when useful (command run, device result, or test name).
- Keep the rest of the checklist unchanged unless the scope is explicitly revised.
- Do not use the Fly endpoint or `/songs/:videoId/audio-stream` in the app.
- Keep the existing uncommitted test-fix behavior working: `flutter test test/services/` must stay green.

## Scope

This work has two independent tracks:

1. **Next songs**: the music_app_server remains the source for related songs and playlist generation. The Flutter app asks the server for the next batch, appends it before the current queue runs out, and falls back to downloaded songs when online sources are unavailable.
2. **Downloads**: audio is resolved and downloaded on the device with NewPipeExtractor, following OfflineTune's approach. A persistent download manager owns concurrency, retry, resume, and UI state.

Out of scope for this implementation:

- Full-video downloads.
- An Android foreground service or background notification for downloads. Persist tasks and resume them when the app is reopened instead.
- A new general settings screen. Put the auto-queue switch in the queue sheet.
- Changing the existing `offline_play` permission gate.
- Removing the old server audio-stream route as part of this change. The app must simply stop calling it.

NewPipeExtractor is GPL-3.0. GPL acceptance is recorded here: license notices and source-availability compliance are part of the deliverables.

---

## Track 1 — Server-backed next songs

### T1.1 Add the next-songs contract

- [x] Add `POST /songs/:videoId/next` to `music_app_server/src/songs/songs.controller.ts`.
- [x] Accept this request body:
  ```json
  {
    "excludeIds": ["videoId1", "videoId2"],
    "limit": 10,
    "maxDurationSeconds": 900,
    "minDurationSeconds": 60,
    "maxPerArtist": 2
  }
  ```
- [x] Return this response shape, using the existing `SearchSongDto` item format:
  ```json
  {
    "source": "related | generated | mixed | none",
    "songs": []
  }
  ```
- [x] Clamp `limit` to 1–20 and make all body fields optional with the defaults shown above.
- [x] Return `source: "none"` and `songs: []` when no candidates remain; do not throw.

### T1.2 Fix the related-songs limit

- [x] Add an optional `limit` query parameter to `GET /songs/:videoId/related` in `songs.controller.ts`.
- [x] Pass the clamped value to `getRelatedSongs` in `songs.service.ts`.
- [x] Keep the existing default working when the parameter is omitted.

### T1.3 Implement server-side candidate selection

- [x] Add `getNextSongs(videoId, options)` to `music_app_server/src/songs/songs.service.ts`.
- [x] Query `getRelatedSongs` first using a larger candidate window than the final limit.
- [x] Apply filters in this order:
  - Exclude the seed video and every ID in `excludeIds`.
  - Deduplicate by normalized video ID and normalized title/artist.
  - Enforce `minDurationSeconds` / `maxDurationSeconds`.
  - Enforce `maxPerArtist`.
  - Stop at `limit`.
- [x] If fewer than `limit` candidates remain after filtering, fill the remainder from `generatePlaylist(videoId, ..., genreFirst: true)` and apply the same filters.
- [x] Deduplicate across both sources and set the correct `source` value.
- [x] Do not add a new YouTube API path or a new Gemini prompt; reuse the existing server enrichment and caching.

### T1.4 Server tests

- [x] Extend `music_app_server/src/songs/songs.service.spec.ts` (and an e2e test if practical) for:
  - Seed and `excludeIds` exclusion.
  - Title/artist deduplication.
  - Duration filtering.
  - Per-artist cap.
  - Limit enforcement.
  - Enough related results means no playlist fallback call.
  - Insufficient related results means fallback fills the remainder.
  - No candidates returns `source: "none"` and an empty list.
  - `/related` honors an explicit `limit`.
- [x] Run:
  ```bash
  cd /Users/luis/Projects/personal/music_app_server
  npm run build
  npm test -- --runInBand
  ```

### T1.5 Add the Flutter server client

- [x] Add `getNextSongs(...)` to `lib/services/music_server_service.dart`.
- [x] Use a 40-second timeout, matching the existing playlist/related calls.
- [x] Parse songs through the existing `_mapSongs` path and return the source.
- [x] Distinguish a successful empty result from a failed request so the queue code can fall back correctly.

### T1.6 Add a queue continuation service

- [x] Create `lib/services/queue_continuation_service.dart`.
- [x] Inject `MusicServerService` and `DownloadService` (or equivalent storage access) into it.
- [x] Online path: request the next batch from the server, passing current queue IDs as `excludeIds`.
- [x] Offline path: pick downloaded songs matching the seed/current queue's artist or genre.
- [x] Apply client-side defensive filtering: exclude queued IDs, deduplicate by ID, enforce duration and artist limits.
- [x] Return the ordered batch and an online/offline source label.
- [x] Keep candidate selection logic out of `MusicPlayerProvider`.
- [x] Add unit tests for filtering, fallback ordering, duplicate removal, offline matching, duration limits, and per-artist limits.

### T1.7 Wire continuation into the player

In `lib/providers/music_player_provider.dart`:

- [x] Remove the old automatic-suggestion path from the position listener.
- [x] Remove the automatic `_startGenreRadio` path from `_nextSongAsync`.
- [x] Trigger continuation once when the last track in the normal queue starts playing, not when it completes. Use a position threshold that leaves at least 20–30 seconds before the end.
- [x] Add a single in-flight guard and a request generation token.
- [x] When the response arrives, append only if the queue still ends with the same seed and no conflicting queue mutation happened.
- [x] Append to `_normalQueue`, save the queue, update the audio handler queue, and call the existing next-audio prefetch.
- [x] Skip continuation when `_autoAddSuggestions` is off, repeat is on, or fast mode is active.
- [x] When the server fails or returns no songs, try the downloaded-songs fallback.
- [x] If both sources are empty, leave the queue ended; do not re-enter the old network fallback loop.
- [x] Leave `addSuggestedToQueue` and other manual suggestion APIs intact for existing widgets.

### T1.8 Implement repeat behavior

- [x] Make the existing repeat toggle meaningful: with repeat on, cycle the existing queue instead of extending it.
- [x] Do not request server continuation while repeat is enabled.
- [x] Make sure repeat works from both natural completion and the manual next action.
- [x] Keep repeat-off behavior unchanged apart from the new continuation path.

### T1.9 Persist the auto-queue switch

- [x] Persist `autoAddSuggestions` in `SharedPreferences`.
- [x] Load the saved value during player initialization.
- [x] Save changes from `toggleAutoAddSuggestions`.
- [x] Keep the default as enabled when no saved value exists.

### T1.10 Update the queue sheet

In `lib/screens/player_screen.dart`:

- [x] Show the current track and upcoming tracks distinctly.
- [x] Add the auto-queue switch backed by the persisted provider setting.
- [x] Add a remove action for upcoming tracks through a new public provider method that adjusts indexes, persists, and updates the audio handler.
- [x] Wire reordering to the existing `reorderQueue` method.
- [x] Add English and Spanish strings to `lib/l10n/app_en.arb` and `lib/l10n/app_es.arb`.
- [x] Run `flutter gen-l10n`; do not hand-edit generated localization files.

### T1.11 Queue tests

- [x] Add Dart tests for `MusicServerService.getNextSongs` response parsing.
- [x] Add tests for repeat suppressing continuation.
- [x] Add tests for append behavior when the queue changes while a request is in flight.
- [x] Add tests for stale-response rejection and duplicate prevention.
- [x] Run `flutter test test/services/` and any new test directories.

---

## Track 2 — On-device downloads with NewPipeExtractor

### T2.1 Add NewPipeExtractor

- [x] Add the JitPack repository to `android/build.gradle.kts`.
- [x] Add `implementation "com.github.TeamNewPipe:NewPipeExtractor:v0.27.1"` to `android/app/build.gradle.kts`.
- [x] Add an explicit OkHttp dependency if it is not already available transitively.

### T2.2 Add desugaring for Android minSdk 23

- [x] Enable `isCoreLibraryDesugaringEnabled = true` in `android/app/build.gradle.kts` under `compileOptions`.
- [x] Add a compatible `desugar_jdk_libs_nio` core-library-desugaring dependency.
- [x] Confirm the app still builds with Java 17 and Kotlin 2.2.20.

### T2.3 Add NewPipeExtractor keep rules

- [x] Add the required rules to `android/app/proguard-rules.pro`:
  ```
  -keep class org.mozilla.javascript.** { *; }
  -keep class org.mozilla.classfile.ClassFileWriter
  -dontwarn org.mozilla.javascript.tools.**
  ```

### T2.4 Implement the OkHttp-backed extractor downloader

- [x] Create `android/app/src/main/kotlin/com/lxmw/musicapp/audio/OkHttpDownloader.kt`.
- [x] Implement NewPipeExtractor's `Downloader` interface.
- [x] Handle redirects, response headers, status codes, bodies, and timeouts.
- [x] Do not block the Android main thread.

### T2.5 Implement the YouTube audio resolver

- [x] Create `android/app/src/main/kotlin/com/lxmw/musicapp/audio/YoutubeAudioResolver.kt`.
- [x] Initialize `NewPipe` once (lazily) with the OkHttp downloader.
- [x] Resolve the video with `StreamInfo.getInfo(...)`.
- [x] Ignore non-URL streams.
- [x] Prefer `audio/mp4`; choose the highest bitrate among the preferred MIME type.
- [x] Fall back to another audio MIME type only when no `audio/mp4` stream exists.
- [x] Return URL, MIME type, bitrate, itag when available, and parsed URL expiry when present.
- [x] Do not cache resolved URLs indefinitely; resolve fresh for every download attempt.

### T2.6 Expose the method channel

- [x] Register `com.lxmw.musicapp/audio_resolver` in `MainActivity.kt`.
- [x] Add `resolveAudioStream` taking `{ "videoId": "..." }`.
- [x] Return a map with `url`, `mimeType`, `bitrate`, `itag`, and `expiresAt` when available.
- [x] Run extraction on a background executor and return results on the main thread.
- [x] Return typed errors: invalid argument, no compatible audio stream, extraction failed.
- [x] Never perform blocking extraction on the platform main thread.

### T2.7 Add the Dart resolver interface

- [x] Create `lib/services/audio_stream_resolver.dart`.
- [x] Define an `AudioStreamResolver` interface.
- [x] Add a `ResolvedAudioStream` model.
- [x] Add `AndroidAudioStreamResolver` wrapping the method channel.
- [x] Convert platform errors into clear exception types the download manager can classify.
- [x] Keep the resolver injectable so fake or alternate resolvers can be used in tests.

### T2.8 Build the download manager state model

- [x] Create an app-wide `DownloadManager` ChangeNotifier, for example at `lib/providers/download_manager.dart`.
- [x] Inject `AudioStreamResolver`, `http.Client`, a directory provider, a persistence store, and a server-sync callback.
- [x] Define states: `queued`, `resolving`, `downloading`, `completed`, `failed`, `cancelled`.
- [x] Provide `enqueue`, `enqueueAll`, `cancel`, `cancelAll`, `retry`, `retryFailed`, and `delete`.
- [x] Deduplicate enqueue requests by song ID.
- [x] Skip songs whose completed file already exists and is valid.

### T2.9 Enforce concurrency and ordering

- [x] Limit active downloads to **3**; queue the rest.
- [x] Use per-song transfer locks.
- [x] Serialise all metadata writes through the manager or a single-writer queue.
- [x] Throttle listener notifications, for example to every 250 ms, rather than notifying for every chunk.

### T2.10 Persist and rehydrate download tasks

- [x] Persist task records under a key such as `download_tasks_v1`.
- [x] Persist song metadata, state, bytes received, and error details.
- [x] On startup, rehydrate queued and interrupted tasks as queued and schedule them.
- [x] Keep the existing `downloaded_songs` metadata format and `download_service.dart` path convention so existing playback continues to work.
- [x] Do not persist a resolved URL across app restarts.

### T2.11 Implement transfer, resume, and retry

- [x] Write to `downloads/<safeId>.part` beside the final file.
- [x] Use the partial file size with a `Range` request when resuming.
- [x] Handle:
  - `206` → append.
  - `200` → restart from zero.
  - `403` / `410` or a likely expiry → resolve a fresh URL once and retry.
  - `416` → restart or finalise valid completed data.
- [x] Validate final size against `Content-Length` when present; otherwise apply a safe minimum-size check.
- [x] Retry transient network errors with limited backoff.
- [x] Keep partial files for explicit retries until the user cancels or deletes.
- [x] Close the response stream and file sink on every error or cancellation path.

### T2.12 Finalise, sync, and delete

- [x] Atomically rename a validated `.part` file to the final path.
- [x] Save completed metadata via the existing metadata format.
- [x] Call the existing server download sync on success.
- [x] On delete, remove the task, final and partial files, and metadata; sync the delete to the server.
- [x] Ensure concurrent completions cannot lose metadata entries.

### T2.13 Remove the temporary Fly stream path

- [x] Remove the Fly `_streamBase` constant from `lib/services/download_service.dart`.
- [x] Remove the old HTTP download implementation from that service.
- [x] Reduce `DownloadService` to storage/metadata operations (path lookup, metadata save/remove, listing, delete).
- [x] Let `DownloadManager` own all transfers.
- [x] Remove every app call to `/audio-stream`.
- [x] Leave the old server route untouched unless a separate cleanup is explicitly planned.

### T2.14 Register the shared provider

- [x] Add `DownloadManager` above the existing providers in `lib/main.dart`.
- [x] Remove the per-screen `DownloadService` instances used to own download actions.
- [x] Ensure all screens observe the same manager state.

### T2.15 Update single-song UI states

- [x] In `lib/screens/player_screen.dart`, replace local `_isDownloading`, `_downloadProgress`, and `_downloadedPath` state with manager-derived state.
- [x] In `lib/widgets/song_list_tile.dart`, replace local download state with manager-derived state.
- [x] Show queued, downloading/progress, downloaded, failed, and retry states.
- [x] Keep the existing `offline_play` permission gate.

### T2.16 Update playlist and batch downloads

- [x] In `lib/screens/library_screen.dart`, replace the widget-owned `_DownloadAllButton` loop with a manager batch.
- [x] Enqueue all missing songs in one call.
- [x] Show "Downloading X of Y".
- [x] Allow cancelling the whole batch.
- [x] Allow retrying failed tracks.
- [x] Keep the batch running after the playlist sheet is closed.
- [x] Refresh the downloaded-song list when the manager reports completion.

### T2.17 Add active/failed download management

- [x] Add an active/failed downloads area in the Library downloaded view.
- [x] Provide cancel, retry, and delete actions there.
- [x] Add English and Spanish text for all new UI strings.

### T2.18 Download tests

- [x] Add `DownloadManager` tests using injected resolver, HTTP client, directory, persistence, and sync callback.
- [x] Cover the three-concurrency limit.
- [x] Cover queue ordering and deduplication.
- [x] Cover skipping existing files.
- [x] Cover atomic rename only after validation.
- [x] Cover resume with `206` and restart with `200`.
- [x] Cover re-resolution on `403`.
- [x] Cover cancellation.
- [x] Cover retry of failed tasks.
- [x] Cover persistence and resume after restart.
- [x] Cover concurrent completions not losing metadata.
- [x] Cover delete removing task, files, metadata, and syncing the delete.
- [x] Add a method-channel contract test for `AndroidAudioStreamResolver` using the test binary messenger.
- [x] Run:
  ```bash
  dart run build_runner build --delete-conflicting-outputs
  flutter test test/services/
  flutter build apk --debug
  ```

### T2.19 Add the GPL notices

- [x] Add the GPL-3.0 license text and NewPipeExtractor attribution to the repository and/or app notices.
- [x] Add a source-availability note consistent with GPL-3.0.
- [x] Mention NewPipeExtractor in the project documentation.

---

## Manual Android acceptance checks

An Android emulator smoke test (`sdk_gphone64_arm64`, Android 16 / API 36)
passed NewPipeExtractor resolution and a real audio download + delete. The
remaining UI/network/process lifecycle checks below still require a manual
device pass.

- [ ] Last song starts → the next batch arrives before it ends with no gap.
- [ ] Auto-queue off → the queue ends normally.
- [ ] Repeat on → the queue cycles and is not extended.
- [ ] Server failure → matching downloaded songs are used for continuation.
- [ ] Queue and continuation state survive closing and reopening the app.
- [ ] Three songs download concurrently → no more than three active requests.
- [ ] Cancel one download and cancel a whole batch.
- [ ] Lose internet mid-download → retry/resume works.
- [ ] Kill and reopen the app → queued/interrupted tasks resume.
- [ ] Downloaded songs play in airplane mode.
- [ ] Download completion and deletion update the downloaded list and server state.
- [ ] Playlist download continues after its sheet is closed.

## Final verification commands

- [x] Run `flutter test test/services/` with all existing and new tests passing.
- [x] Run `flutter build apk --debug` successfully with NewPipeExtractor and desugaring enabled.
- [x] Run the server build and tests successfully.
- [x] Confirm no app code references the Fly endpoint or `/audio-stream`.
- [x] Record manual results, device model, and Android version in the completion notes below.

## Completion notes

Implementation completed 2026-12-17:

| Task ID | Commit | Verification / notes |
| --- | --- | --- |
| T1.1–T1.11 | `develop` implementation commit | Server build passed; 136 server tests passed (5 skipped); Flutter `test/services/` passed 93 tests. |
| T2.1–T2.19 | `develop` implementation commit | `flutter build apk --debug` succeeded. Emulator smoke test passed extraction and real audio download/delete. |

Reviewed by:

Review date:

Baseline commit: `83d0421547a8d12f3251b319c9b131000057c1e9`

Verification details:

- Flutter: `flutter test test/services/` — 93 passed.
- Flutter: `flutter analyze` — no errors (existing info/warning items only).
- Android: `flutter build apk --debug` — built successfully.
- Server: `npm run build` — passed.
- Server: `npm test -- --runInBand` — 136 passed, 5 skipped, 1 suite skipped.
- Emulator smoke (Android 16 / API 36): `resolveAudioStream` returned a direct
  audio URL, and a real download completed, validated, and was deleted.

---

## Revision 2 — OfflineTune-style SimilarMix queue (implemented)

This supersedes the continuation behavior described in T1.6, T1.7 and T1.11.
The behavior was checked against the decompiled OfflineTune 4.5.5 APK.

- [x] Server accepts seed title, artist, genres and release year with `/songs/:videoId/next`.
- [x] Server filters unrelated candidates, long videos, variants (live/cover/remix/etc.), duplicates, and caps two songs per artist.
- [x] Server scores candidates by same artist, exact/compatible genre family, title-token similarity, and release-year proximity.
- [x] Client has strict online and offline batch paths; online never falls back to downloads and offline never calls the server.
- [x] Offline candidates are matched only against the seed artist or compatible genre.
- [x] Client applies the same SimilarMix filtering/scoring and returns up to 15 songs.
- [x] Player stores the batch as a persisted pending mix buffer instead of appending it all to the queue.
- [x] Queue sheet shows the whole pending mix under “Up Next · Similar Mix”.
- [x] At track end exactly one pending song is promoted into the queue and played.
- [x] A new batch is built only after the pending buffer is empty, using the newest current song as the new seed.
- [x] Manually queued songs still take priority over the pending mix.
- [x] Turning auto-queue off clears the pending mix; a new manual play clears it too.
- [x] Flutter service tests: 96 passed.
- [x] Server build/tests: 137 passed, 5 skipped, 1 suite skipped.
- [x] Flutter analyze: no errors; debug APK built successfully.
