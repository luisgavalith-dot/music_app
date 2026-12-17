# Whisper STT Integration — Build & Setup

## 1. Initialize whisper.cpp source (required)
The native library is built from whisper.cpp, included as a git submodule at `android/app/src/main/cpp/whisper.cpp` (pinned to an upstream commit). Initialize it after cloning:

```bash
git submodule update --init --recursive
```

The Android NDK compatibility changes for `ggml-cpu.c` and `ggml-version.h` live in `android/app/src/main/cpp/whisper_overrides/` and are selected by `CMakeLists.txt`, so the submodule can stay at the upstream commit. CI checks out submodules recursively.

## 2. Model file (~60 MB)
`WhisperService.ensureModel()` downloads `ggml-base.bin` from a URL you host. Whisper.cpp does not ship a model in the repo, and redistributing one may be restricted. Provide your own:

- Quantized base model (recommended): `ggml-base.q5_0.bin` (~63 MB) — multilingual.
- English only: `ggml-base.en.q5_0.bin` (~63 MB).

Host it (e.g., your workers.dev/CDN) and compute its SHA-256. Pass `modelUrl` and `expectedSha256` to `WhisperService.instance.ensureModel(...)` at app start (e.g., in `main.dart` after `Firebase.initializeApp`).

Example:
```dart
await WhisperService.instance.ensureModel(
  modelUrl: 'https://your-cdn/ggml-base.q5_0.bin',
  expectedSha256: '<sha256 hex>',
);
```

## 3. Build
Requires Android NDK (already pinned via `flutter.ndkVersion`) and CMake >= 3.18.1.

```bash
cd /Users/luis/Projects/personal/music_app
flutter build apk --release
# or
flutter build apk --split-per-abi
```

The CMake build compiles `ggml` + `whisper.cpp` + `whisper_ffi.c` into `libwhisper.so` per ABI and packages it into the APK.

## 4. Dart FFI
`WhisperFFI` loads `libwhisper.so` via `DynamicLibrary.open('libwhisper.so')`. On Android the CMake-built `.so` is bundled in the app's native library directory and resolvable by soname.

## 5. How it works
- `ensureModel()` downloads + SHA-256 verifies the model into `app_documents/whisper/models/ggml-base.bin` (one-time, ~60 MB).
- `transcribe()` spawns a background Dart isolate:
  1. `ffmpeg_kit_flutter` decodes the audio file to 16 kHz mono PCM (`s16le`).
  2. PCM int16 → float32 (normalized to [-1, 1]).
  3. `whisper_ffi_init` loads the model; `whisper_ffi_transcribe` runs `whisper_full`.
  4. Segments (text + start/end ms) stream back via `SendPort`.
- Results are cached as JSON in `app_documents/whisper_cache/<hash>.json` keyed by song id + audio URL + title + artist, so re-plays skip re-transcription.

## 6. ABI notes
`flutter build apk --release --split-per-abi` produces arm64-v8a, armeabi-v7a and x86_64 APKs. Do not add an `ndk.abiFilters` block while using `--split-per-abi`: AGP rejects conflicting ABI filters. `whisper.cpp` is compiled with `-O3 -ffast-math`; arm64 gets `-march=armv8.2-a+dotprod` for quantized matmul acceleration.

## 7. Permissions
No new Android permissions are strictly required (model download uses internet, which the app already has). If targeting scoped storage on older Android, ensure `requestLegacyExternalStorage` or use `path_provider` documents dir (already used).
