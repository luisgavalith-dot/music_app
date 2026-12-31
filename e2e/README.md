# Maestro E2E flows

E2E tests drive the real app on the Android emulator (taps by visible text /
accessibility label), so they exercise the same path a user would — including
the WebView player.

## Install Maestro

macOS (official installer — NOT `brew install maestro`, which is a different
product):

```bash
brew install mobile-dev-inc/tap/maestro
# or: curl -Ls "https://get.maestro.mobile.dev" | bash
```

Maestro needs Java 17+:

```bash
export JAVA_HOME=~/.sdkman/candidates/java/17.0.18-amzn
export PATH="$JAVA_HOME/bin:$HOME/.maestro/bin:$PATH"
maestro --version
```

## Run the flows

1. Boot the emulator (AVD `android15`, device id `emulator-5554`) and install
   the app:

   ```bash
   export PATH="$HOME/development/flutter-3.29.3/bin:$PATH"
   flutter run --debug   # or: flutter build apk --debug && adb install -r build/app/outputs/flutter-apk/app-debug.apk
   ```

2. Run a single flow:

   ```bash
   export PATH="/Applications/Maestro.app/Contents/MacOS:$PATH"   # or ~/.maestro/bin
   maestro test e2e/playlist_save_flow.yaml
   ```

   Or run every flow with the runner script (checks emulator + app, prints a
   per-flow summary, exits non-zero on any failure):

   ```bash
   ./e2e/run_e2e.sh
   # subset: MAESTO_FLOWS="playlist_save_flow.yaml" ./e2e/run_e2e.sh
   ```

## Flows

| Flow | What it covers |
|------|----------------|
| `playlist_save_flow.yaml` | Session playlist: play songs, auto-save to Recently Played |
| `library_navigation_flow.yaml` | Library tab, sub-tab switching (Songs / Playlists) |
| `library_selection_flow.yaml` | Long-press selection mode: select, multi-select, close |
| `search_flow.yaml` | Search tab: type query, submit, results render |
| `search_filters_flow.yaml` | Filter chips: Overview → Songs → back to Overview |
| `search_see_all_flow.yaml` | "See all Songs" opens the full results list |
| `search_clear_flow.yaml` | Clear (X) button resets the search |
| `search_back_flow.yaml` | Results survive tab switch; back clears results (stays on Search); back on empty Search → Home |
| `recent_remove_flow.yaml` | Long-press a Recently Played card → confirm dialog → remove |

## Writing flows — element selectors, not coordinates

Taps target **named elements** (Semantics labels / visible text), never
coordinates, so flows work on any screen size. The app exposes Semantics
labels for everything the flows need:

- Bottom nav: `Home`, `Search`, `Library` (`lib/main.dart` `_navItem`)
- Library sub-tabs: `Songs tab`, `Playlists tab`, `Artists tab`, `Genres tab`
- Selection bar close button: `Close selection` (tooltip)
- Recently Played cards: `Recent playlist <name>` (`lib/widgets/recent_songs_grid.dart`)
- Mini player: `Open player` (`lib/main.dart`); player Next button: `Next song`, collapse button: `Close player` (`lib/screens/player_screen.dart`)
- Song cards: `Song card <title>` (`lib/widgets/song_card.dart`); Suggested-section cards: `Suggested song card <title>` (section param on `SongCardList`)
- Song list rows: `Song row <title>` (`lib/widgets/song_list_tile.dart`)
- Search clear button: `Clear search` (`lib/screens/search_screen.dart`); search field hint: `Songs, artists, mixes...`

If you add UI a flow needs to touch, wrap it in `Semantics(label: ...)` (or
give the IconButton a `tooltip`) so flows can target it by name.

Two matching gotchas:
- Maestro matches **whole semantics nodes**. Flutter merges a row's title +
  artist (or a tab's label + "Tab 1 of 4") into one node, so plain text
  rarely matches — use a trailing `.*` regex (`"Songs tab.*"`).
- Long-press uses the `longPressOn` command (`tapOn` has no `longPress`
  property in Maestro 2.x).

## Notes / gotchas

- The app must be built with `SemanticsBinding.ensureSemantics()` in `main()`
  (already in `lib/main.dart`) or Maestro sees only system UI, not Flutter
  labels.
- `launchApp` kills an attached `flutter run` session ("Lost connection to
  device"); the app then runs standalone — that is expected.
- Percentage point taps (`"17%,97%"`) land reliably on the bottom nav; raw
  `adb input tap` gets intercepted by the mini player.
- While the YouTube WebView plays, `adb shell uiautomator dump` fails with
  "could not get idle state" — that is expected; Maestro uses the semantics
  tree instead.
