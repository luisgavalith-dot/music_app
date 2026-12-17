# Next Songs and On-Device Downloads — Implementation Plan

Status: planned

Review baseline: `83d0421547a8d12f3251b319c9b131000057c1e9`

The baseline is the `develop` commit immediately before this plan was added.
Review the implementation with:

```bash
git diff 83d0421547a8d12f3251b319c9b131000057c1e9..develop
git log --oneline 83d0421547a8d12f3251b319c9b131000057c1e9..develop
```

## How to use this checklist

- Every implementation step is a checkbox. Change `- [ ]` to `- [x]` only after the change is implemented and verified.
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

- [ ] Add `POST /songs/:videoId/next` to `music_app_server/src/songs/songs.controller.ts`.
- [ ] Accept this request body:
  ```json
  {
    "excludeIds": ["videoId1", "videoId2"],
    "limit": 10,
    "maxDurationSeconds": 900,
    "minDurationSeconds": 60,
    "maxPerArtist": 2
  }
  ```
- [ ] Return this response shape, using the existing `SearchSongDto` item format:
  ```json
  {
    "source": "related | generated | mixed | none",
    "songs": []
  }
  ```
- [ ] Clamp `limit` to 1–20 and make all body fields optional with the defaults shown above.
- [ ] Return `source: "none"` and `songs: []` when no candidates remain; do not throw.

### T1.2 Fix the related-songs limit

- [ ] Add an optional `limit` query parameter to `GET /songs/:videoId/related` in `songs.controller.ts`.
- [ ] Pass the clamped value to `getRelatedSongs` in `songs.service.ts`.
- [ ] Keep the existing default working when the parameter is omitted.

### T1.3 Implement server-side candidate selection

- [ ] Add `getNextSongs(videoId, options)` to `music_app_server/src/songs/songs.service.ts`.
- [ ] Query `getRelatedSongs` first using a larger candidate window than the final limit.
- [ ] Apply filters in this order:
  - Exclude the seed video and every ID in `excludeIds`.
  - Deduplicate by normalized video ID and normalized title/artist.
  - Enforce `minDurationSeconds` / `maxDurationSeconds`.
  - Enforce `maxPerArtist`.
  - Stop at `limit`.
- [ ] If fewer than `limit` candidates remain after filtering, fill the remainder from `generatePlaylist(videoId, ..., genreFirst: true)` and apply the same filters.
- [ ] Deduplicate across both sources and set the correct `source` value.
- [ ] Do not add a new YouTube API path or a new Gemini prompt; reuse the existing server enrichment and caching.

### T1.4 Server tests

- [ ] Extend `music_app_server/src/songs/songs.service.spec.ts` (and an e2e test if practical) for:
  - Seed and `excludeIds` exclusion.
  - Title/artist deduplication.
  - Duration filtering.
  - Per-artist cap.
  - Limit enforcement.
  - Enough related results means no playlist fallback call.
  - Insufficient related results means fallback fills the remainder.
  - No candidates returns `source: "none"` and an empty list.
  - `/related` honors an explicit `limit`.
- [ ] Run:
  ```bash
  cd /Users/luis/Projects/personal/music_app_server
  npm run build
  npm test -- --runInBand
  ```

### T1.5 Add the Flutter server client

- [ ] Add `getNextSongs(...)` to `lib/services/music_server_service.dart`.
- [ ] Use a 40-second timeout, matching the existing playlist/related calls.
- [ ] Parse songs through the existing `_mapSongs` path and return the source.
- [ ] Distinguish a successful empty result from a failed request so the queue code can fall back correctly.

### T1.6 Add a queue continuation service

- [ ] Create `lib/services/queue_continuation_service.dart`.
- [ ] Inject `MusicServerService` and `DownloadService` (or equivalent storage access) into it.
- [ ] Online path: request the next batch from the server, passing current queue IDs as `excludeIds`.
- [ ] Offline path: pick downloaded songs matching the seed/current queue's artist or genre.
- [ ] Apply client-side defensive filtering: exclude queued IDs, deduplicate by ID, enforce duration and artist limits.
- [ ] Return the ordered batch and an online/offline source label.
- [ ] Keep candidate selection logic out of `MusicPlayerProvider`.
- [ ] Add unit tests for filtering, fallback ordering, duplicate removal, offline matching, duration limits, and per-artist limits.

### T1.7 Wire continuation into the player

In `lib/providers/music_player_provider.dart`:

- [ ] Remove the old automatic-suggestion path from the position listener.
- [ ] Remove the automatic `_startGenreRadio` path from `_nextSongAsync`.
- [ ] Trigger continuation once when the last track in the normal queue starts playing, not when it completes. Use a position threshold that leaves at least 20–30 seconds before the end.
- [ ] Add a single in-flight guard and a request generation token.
- [ ] When the response arrives, append only if the queue still ends with the same seed and no conflicting queue mutation happened.
- [ ] Append to `_normalQueue`, save the queue, update the audio handler queue, and call the existing next-audio prefetch.
- [ ] Skip continuation when `_autoAddSuggestions` is off, repeat is on, or fast mode is active.
- [ ] When the server fails or returns no songs, try the downloaded-songs fallback.
- [ ] If both sources are empty, leave the queue ended; do not re-enter the old network fallback loop.
- [ ] Leave `addSuggestedToQueue` and other manual suggestion APIs intact for existing widgets.

### T1.8 Implement repeat behavior

- [ ] Make the existing repeat toggle meaningful: with repeat on, cycle the existing queue instead of extending it.
- [ ] Do not request server continuation while repeat is enabled.
- [ ] Make sure repeat works from both natural completion and the manual next action.
- [ ] Keep repeat-off behavior unchanged apart from the new continuation path.

### T1.9 Persist the auto-queue switch

- [ ] Persist `autoAddSuggestions` in `SharedPreferences`.
- [ ] Load the saved value during player initialization.
- [ ] Save changes from `toggleAutoAddSuggestions`.
- [ ] Keep the default as enabled when no saved value exists.

### T1.10 Update the queue sheet

In `lib/screens/player_screen.dart`:

- [ ] Show the current track and upcoming tracks distinctly.
- [ ] Add the auto-queue switch backed by the persisted provider setting.
- [ ] Add a remove action for upcoming tracks through a new public provider method that adjusts indexes, persists, and updates the audio handler.
- [ ] Wire reordering to the existing `reorderQueue` method.
- [ ] Add English and Spanish strings to `lib/l10n/app_en.arb` and `lib/l10n/app_es.arb`.
- [ ] Run `flutter gen-l10n`; do not hand-edit generated localization files.

### T1.11 Queue tests

- [ ] Add Dart tests for `MusicServerService.getNextSongs` response parsing.
- [ ] Add tests for repeat suppressing continuation.
- [ ] Add tests for append behavior when the queue changes while a request is in flight.
- [ ] Add tests for stale-response rejection and duplicate prevention.
- [ ] Run `flutter test test/services/` and any new test directories.

---

## Track 2 — On-device downloads with NewPipeExtractor

### T2.1 Add NewPipeExtractor

- [ ] Add the JitPack repository to `android/build.gradle.kts`.
- [ ] Add `implementation "com.github.TeamNewPipe:NewPipeExtractor:v0.27.1"` to `android/app/build.gradle.kts`.
- [ ] Add an explicit OkHttp dependency if it is not already available transitively.

### T2.2 Add desugaring for Android minSdk 23

- [ ] Enable `isCoreLibraryDesugaringEnabled = true` in `android/app/build.gradle.kts` under `compileOptions`.
- [ ] Add a compatible `desugar_jdk_libs_nio` core-library-desugaring dependency.
- [ ] Confirm the app still builds with Java 17 and Kotlin 2.2.20.

### T2.3 Add NewPipeExtractor keep rules

- [ ] Add the required rules to `android/app/proguard-rules.pro`:
  ```
  -keep class org.mozilla.javascript.** { *; }
  -keep class org.mozilla.classfile.ClassFileWriter
  -dontwarn org.mozilla.javascript.tools.**
  ```

### T2.4 Implement the OkHttp-backed extractor downloader

- [ ] Create `android/app/src/main/kotlin/com/lxmw/musicapp/audio/OkHttpDownloader.kt`.
- [ ] Implement NewPipeExtractor's `Downloader` interface.
- [ ] Handle redirects, response headers, status codes, bodies, and timeouts.
- [ ] Do not block the Android main thread.

### T2.5 Implement the YouTube audio resolver

- [ ] Create `android/app/src/main/kotlin/com/lxmw/musicapp/audio/YoutubeAudioResolver.kt`.
- [ ] Initialize `NewPipe` once (lazily) with the OkHttp downloader.
- [ ] Resolve the video with `StreamInfo.getInfo(...)`.
- [ ] Ignore non-URL streams.
- [ ] Prefer `audio/mp4`; choose the highest bitrate among the preferred MIME type.
- [ ] Fall back to another audio MIME type only when no `audio/mp4` stream exists.
- [ ] Return URL, MIME type, bitrate, itag when available, and parsed URL expiry when present.
- [ ] Do not cache resolved URLs indefinitely; resolve fresh for every download attempt.

### T2.6 Expose the method channel

- [ ] Register `com.lxmw.musicapp/audio_resolver` in `MainActivity.kt`.
- [ ] Add `resolveAudioStream` taking `{ "videoId": "..." }`.
- [ ] Return a map with `url`, `mimeType`, `bitrate`, `itag`, and `expiresAt` when available.
- [ ] Run extraction on a background executor and return results on the main thread.
- [ ] Return typed errors: invalid argument, no compatible audio stream, extraction failed.
- [ ] Never perform blocking extraction on the platform main thread.

### T2.7 Add the Dart resolver interface

- [ ] Create `lib/services/audio_stream_resolver.dart`.
- [ ] Define an `AudioStreamResolver` interface.
- [ ] Add a `ResolvedAudioStream` model.
- [ ] Add `AndroidAudioStreamResolver` wrapping the method channel.
- [ ] Convert platform errors into clear exception types the download manager can classify.
- [ ] Keep the resolver injectable so fake or alternate resolvers can be used in tests.

### T2.8 Build the download manager state model

- [ ] Create an app-wide `DownloadManager` ChangeNotifier, for example at `lib/providers/download_manager.dart`.
- [ ] Inject `AudioStreamResolver`, `http.Client`, a directory provider, a persistence store, and a server-sync callback.
- [ ] Define states: `queued`, `resolving`, `downloading`, `completed`, `failed`, `cancelled`.
- [ ] Provide `enqueue`, `enqueueAll`, `cancel`, `cancelAll`, `retry`, `retryFailed`, and `delete`.
- [ ] Deduplicate enqueue requests by song ID.
- [ ] Skip songs whose completed file already exists and is valid.

### T2.9 Enforce concurrency and ordering

- [ ] Limit active downloads to **3**; queue the rest.
- [ ] Use per-song transfer locks.
- [ ] Serialise all metadata writes through the manager or a single-writer queue.
- [ ] Throttle listener notifications, for example to every 250 ms, rather than notifying for every chunk.

### T2.10 Persist and rehydrate download tasks

- [ ] Persist task records under a key such as `download_tasks_v1`.
- [ ] Persist song metadata, state, bytes received, and error details.
- [ ] On startup, rehydrate queued and interrupted tasks as queued and schedule them.
- [ ] Keep the existing `downloaded_songs` metadata format and `download_service.dart` path convention so existing playback continues to work.
- [ ] Do not persist a resolved URL across app restarts.

### T2.11 Implement transfer, resume, and retry

- [ ] Write to `downloads/<safeId>.part` beside the final file.
- [ ] Use the partial file size with a `Range` request when resuming.
- [ ] Handle:
  - `206` → append.
  - `200` → restart from zero.
  - `403` / `410` or a likely expiry → resolve a fresh URL once and retry.
  - `416` → restart or finalise valid completed data.
- [ ] Validate final size against `Content-Length` when present; otherwise apply a safe minimum-size check.
- [ ] Retry transient network errors with limited backoff.
- [ ] Keep partial files for explicit retries until the user cancels or deletes.
- [ ] Close the response stream and file sink on every error or cancellation path.

### T2.12 Finalise, sync, and delete

- [ ] Atomically rename a validated `.part` file to the final path.
- [ ] Save completed metadata via the existing metadata format.
- [ ] Call the existing server download sync on success.
- [ ] On delete, remove the task, final and partial files, and metadata; sync the delete to the server.
- [ ] Ensure concurrent completions cannot lose metadata entries.

### T2.13 Remove the temporary Fly stream path

- [ ] Remove the Fly `_streamBase` constant from `lib/services/download_service.dart`.
- [ ] Remove the old HTTP download implementation from that service.
- [ ] Reduce `DownloadService` to storage/metadata operations (path lookup, metadata save/remove, listing, delete).
- [ ] Let `DownloadManager` own all transfers.
- [ ] Remove every app call to `/audio-stream`.
- [ ] Leave the old server route untouched unless a separate cleanup is explicitly planned.

### T2.14 Register the shared provider

- [ ] Add `DownloadManager` above the existing providers in `lib/main.dart`.
- [ ] Remove the per-screen `DownloadService` instances used to own download actions.
- [ ] Ensure all screens observe the same manager state.

### T2.15 Update single-song UI states

- [ ] In `lib/screens/player_screen.dart`, replace local `_isDownloading`, `_downloadProgress`, and `_downloadedPath` state with manager-derived state.
- [ ] In `lib/widgets/song_list_tile.dart`, replace local download state with manager-derived state.
- [ ] Show queued, downloading/progress, downloaded, failed, and retry states.
- [ ] Keep the existing `offline_play` permission gate.

### T2.16 Update playlist and batch downloads

- [ ] In `lib/screens/library_screen.dart`, replace the widget-owned `_DownloadAllButton` loop with a manager batch.
- [ ] Enqueue all missing songs in one call.
- [ ] Show "Downloading X of Y".
- [ ] Allow cancelling the whole batch.
- [ ] Allow retrying failed tracks.
- [ ] Keep the batch running after the playlist sheet is closed.
- [ ] Refresh the downloaded-song list when the manager reports completion.

### T2.17 Add active/failed download management

- [ ] Add an active/failed downloads area in the Library downloaded view.
- [ ] Provide cancel, retry, and delete actions there.
- [ ] Add English and Spanish text for all new UI strings.

### T2.18 Download tests

- [ ] Add `DownloadManager` tests using injected resolver, HTTP client, directory, persistence, and sync callback.
- [ ] Cover the three-concurrency limit.
- [ ] Cover queue ordering and deduplication.
- [ ] Cover skipping existing files.
- [ ] Cover atomic rename only after validation.
- [ ] Cover resume with `206` and restart with `200`.
- [ ] Cover re-resolution on `403`.
- [ ] Cover cancellation.
- [ ] Cover retry of failed tasks.
- [ ] Cover persistence and resume after restart.
- [ ] Cover concurrent completions not losing metadata.
- [ ] Cover delete removing task, files, metadata, and syncing the delete.
- [ ] Add a method-channel contract test for `AndroidAudioStreamResolver` using the test binary messenger.
- [ ] Run:
  ```bash
  dart run build_runner build --delete-conflicting-outputs
  flutter test test/services/
  flutter build apk --debug
  ```

### T2.19 Add the GPL notices

- [ ] Add the GPL-3.0 license text and NewPipeExtractor attribution to the repository and/or app notices.
- [ ] Add a source-availability note consistent with GPL-3.0.
- [ ] Mention NewPipeExtractor in the project documentation.

---

## Manual Android acceptance checks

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

- [ ] Run `flutter test test/services/` with all existing and new tests passing.
- [ ] Run `flutter build apk --debug` successfully with NewPipeExtractor and desugaring enabled.
- [ ] Run the server build and tests successfully.
- [ ] Confirm no app code references the Fly endpoint or `/audio-stream`.
- [ ] Record manual results, device model, and Android version in the completion notes below.

## Completion notes

Fill this in as tasks are completed:

| Task ID | Commit | Verification / notes |
| --- | --- | --- |
|  |  |  |

Reviewed by:

Review date:

Baseline commit: `83d0421547a8d12f3251b319c9b131000057c1e9`

