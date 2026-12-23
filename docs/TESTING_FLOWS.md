# Testing Flows — Manual QA Guide

Flows validated on emulator (`emulator-5554`, Android API 35) with the app running in debug mode.
Build/run: see `AGENTS.md` at repo root (pinned Flutter 3.29.3).

---

## 1. Search → Playback → Queue Continuation

**What was verified:** searching for an artist/song, tapping a result, and the app playing
tracks back-to-back for over an hour with 20+ automatic transitions — every track played
to its natural end.

### Steps
1. Launch the app (`flutter run -d emulator-5554 --debug`).
2. Tap the **Search** tab.
3. Type a query, e.g. `nene malo chucha marca` (Ecuador-popular cumbia artist).
4. Confirm results load with tabs: **Overview / Songs / Mixes / Videos / Artists**.
5. Tap a song from the results (e.g. "Chica Ideal — Sebastián Yatra & Guaynaa").
6. Let it play. Do NOT interact — the app should auto-advance through suggestions.

### Expected
- Song starts playing within a few seconds.
- When a track ends, the next one starts automatically (~2s gap between tracks).
- Playback continues indefinitely (validated 1+ hour, 20+ transitions).

### Verify via adb
```bash
# Audio focus log: each abandon→request pair = one full track played.
# The gap duration ≈ the song's real length (validates full playback).
adb -s emulator-5554 shell "dumpsys audio" | grep -E "requestAudioFocus|abandonAudioFocus" | tail -10

# Media session state (PLAYING, current track metadata):
adb -s emulator-5554 shell "dumpsys media_session" | grep -E "state=PlaybackState|description"
```

Expected focus log pattern (from a real run):
```
abandonAudioFocus() ... clientId=...AudioFocusDelegate@...
requestAudioFocus() ... callingPack=com.lxmw.musicapp req=1 flags=0x0
```
Gap between an `abandon` and the next `request` ≈ 2s (track transition).
Gap between a `request` and the next `abandon` ≈ full song duration.

---

## 2. Song Completion Detection (no early skip / no stuck track)

**What was fixed:** truncated-int comparison could mark a song complete up to 1s early;
the completed-state check could double-advance after a replay/seek.

### Steps
1. Play a known-length song (e.g. 3:08 "Me Rehúso — Danny Ocean").
2. Let it run to the very end without touching the player.
3. Watch the transition to the next track.

### Expected
- Transition happens only when position actually reaches duration.
- No double-advance (next track starts exactly once).
- If the song is replayed/seeked near the end, it does NOT auto-skip.

### Verify via adb
```bash
# Position vs duration at the moment of transition:
adb -s emulator-5554 shell "dumpsys media_session" | grep -B2 -A4 "state=PlaybackState"
```

---

## 3. Search Playlists Saved to Recently Played

**What was fixed:** `searchQuery` was passed by the search screen but ignored by
`playSong`, so `_pendingPlaylistName`/`_pendingPlaylistSongs` were never set and
`savePlaylist` could never fire — "Recently Played" stayed empty.

### Steps
1. Search for something (e.g. `nene malo`) and tap a result.
2. Let the auto-generated suggestions play. The playlist is saved when ≥30% of the
   suggested tracks are "liked" (listened ≥50% of their length, or ≥3 min for songs
   longer than 6 min).
3. Let at least 2–3 suggested tracks play most of the way through.
4. Go back to **Home** and check the **Recently Played** section.

### Expected
- A playlist named after the search query appears in Recently Played.
- It contains the tapped song + the auto-suggested tracks that were queued.

### Verify via adb / logs
```bash
# Watch for the save in flutter run console output (rlog lines from
# PlayHistoryService.savePlaylist).
```
Note: the save only fires on the liked-threshold condition — a quick skip-through
will NOT create a playlist (by design).

---

## 4. WebView Playback Robustness

**What was fixed:** platform-channel sends crashed when the engine detached; stale
queued commands (e.g. an old `load`) fired against the wrong video after the WebView
became ready.

### Steps
1. Start playing a song.
2. Immediately (within the first seconds, while the WebView is still initializing)
   tap another song.
3. Repeat a couple of times quickly.
4. Also: background the app mid-song, return, and keep playing.

### Expected
- No crash when switching songs rapidly during WebView startup.
- The player always loads the song you actually tapped (not a stale queued one).
- Backgrounding/foregrounding does not kill playback.

---

## 5. Stream URL Resolution (no long hangs)

**What was fixed:** ios/tv/safari client fallbacks added ~160s of doomed timeouts
before failing. Only the android client reliably returns streams.

### Steps
1. Play several songs in a row (5+).
2. Time how long each "start playback" takes.

### Expected
- Each track starts within a few seconds, or fails fast with a visible error —
  never a 2–3 minute silent hang.
- After 4 consecutive failures, playback stops with an explicit error message
  ("Playback stopped — several songs failed to load…") instead of failing silently.

---

## 6. Background Audio Caching

**What was fixed:** caching was scheduled with `Future.delayed(duration + 5s)` which
never fired if the app was killed first. Now the previous song is cached when the
next one starts.

### Steps
1. Play song A for ~30 seconds.
2. Skip to song B.
3. Kill the app, go offline (airplane mode), relaunch.
4. Open song A from history/downloads.

### Expected
- Song A plays from local cache (it was cached in the background when B started).

---

## Quick smoke checklist

| # | Flow | Pass criteria |
|---|------|---------------|
| 1 | Search & play | Results load, song starts |
| 2 | Auto-continue | 3+ tracks play back-to-back unattended |
| 3 | Full-length playback | focus-log gaps ≈ real song durations |
| 4 | Recently Played | search session appears as playlist after enough listening |
| 5 | Rapid song switching | no crash, correct track loads |
| 6 | Failure handling | 4 failures → visible error, not silence |
| 7 | Offline replay | previously played song available from cache |
