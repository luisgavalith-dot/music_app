# Maestro E2E flows

Run with (emulator must be booted and the app installed):

```bash
export PATH="/Applications/Maestro.app/Contents/MacOS:$PATH"
maestro test maestro/playlist_save_flow.yaml
```

Flows drive the real app UI (taps by visible text / accessibility label),
so they exercise the same path a user would — including the WebView player.
