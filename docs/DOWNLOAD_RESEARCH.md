# YouTube Audio Download — Research & Attempted Solutions

## Core Constraint
YouTube `rqh=1` URLs are IP-locked. The URL contains `ip=X.X.X.X` and is only
fetchable from that exact IP. Cloud Run's IP (`136.124.35.190`) is flagged by
YouTube bot detection. The device IP (`190.96.100.43`) works in Chromium's QUIC
stack but not in standard HTTP/1.1 or HTTP/2 clients.

## Attempted Solutions (ALL FAILED)

### 1. youtube_explode_dart (direct, android/ios/androidVr clients)
- Error: `YoutubeExplodeException: Video X returned 403 (stream: 137)`
- Reason: HTTP/1.1, IP-flagged, rqh=1 enforcement

### 2. Server proxy (fetch_stream.py via subprocess yt-dlp --get-url)
- Error: `yt-dlp failed: WARNING: No title found... Sign in to confirm not a bot`
- Reason: Cloud Run IP flagged, subprocess yt-dlp bot check

### 3. Server proxy (fetch_stream.py via yt-dlp Python library)
- Error: `Sign in to confirm you're not a bot`
- Reason: Cloud Run IP flagged regardless of yt-dlp mode

### 4. youtube_explode_dart + WebView cookies (_CookieHttpClient)
- Error: `YoutubeExplodeException: 403 (stream: 137)`
- Reason: Cookies don't bypass IP-lock on HTTP/1.1

### 5. youtube_explode_dart with tvSimplyEmbedded + androidVr clients
- Error: `YoutubeExplodeException: 403 (stream: 137)`
- Reason: Same HTTP/1.1 IP-lock

### 6. HttpURLConnection (native Android) with captured SABR URL
- Result: HTTP 200 but only 31 bytes — `application/vnd.yt-ump` (SABR binary protocol)
- Reason: WebView uses WEB_EMBEDDED_PLAYER which uses SABR; plain HTTP gets
  the SABR handshake response not actual audio bytes

### 7. OkHttp 4.12 with server-resolved URL (server IP-locked)
- Error: HTTP 403
- Reason: Server resolves URL with its own IP (136.x); device fetching that
  URL gets 403 because IP doesn't match

### 8. OkHttp with device-captured SABR URL (stripped sabr=1 params)
- Error: HTTP 403
- Reason: Even with SABR params stripped, URL is IP-locked. OkHttp uses
  HTTP/1.1/2 — URL requires HTTP/3 QUIC (see Alt-Svc: h3=":443" header)

### 9. shouldInterceptRequest tee approach
- Result: Interceptor never fires for the song being downloaded
- Reason: Chromium buffers segments aggressively; seekTo(0) doesn't trigger
  new network request because beginning is already buffered

### 10. Android DownloadManager
- Error: resolve step fails (`Sign in to confirm not a bot` from server)
- Root cause: Same as #3 — server can't resolve URL

### 11. WebView fetch() via JS (InnerTube direct)
- Error: CORS blocked (`No Access-Control-Allow-Origin`)
- Reason: YouTube doesn't allow cross-origin POST from our server origin

### 12. Server proxy InnerTube resolve + WebView fetch bytes
- Result in browser: `{started: true, total: 11832459}` then CORS error on bytes
- Result on device: Would work in WebView (no CORS enforcement) but URL is
  locked to server IP, not device IP → 403

## Why Nothing Works
The URL resolution (getting a valid googlevideo URL) requires the requesting IP
to match the URL's `ip=` parameter. Resolution from Cloud Run → URL locked to
Cloud Run IP → 403 from device. Resolution from device → needs yt-dlp on device.

Chromium on the device handles this transparently because it uses HTTP/3 QUIC
which YouTube allows from any IP for playback (but not for plain HTTP downloads).

## What DOES Work
- **Playback**: WebView IFrame API → Chromium QUIC → no IP issues
- **Local yt-dlp**: Running fetch_stream.py locally works because local machine
  resolves AND fetches from same IP. Confirmed: 11.8MB in ~5s locally.

## Viable Remaining Options

### A. Deploy youtube-audio-player FastAPI app on non-GCP infrastructure
- Railway, Render, Fly.io, DigitalOcean, Hetzner VPS
- These have residential/datacenter IPs not flagged by YouTube
- The app already exists at /Users/luis/Projects/personal/youtube-audio-player
- Would work as a streaming proxy endpoint: GET /api/stream/:videoId
- Requires: Dockerfile (exists), auth setup, deploy config

### B. Use an existing third-party API
- y2mate.gs, cobalt.tools, various "yt-dlp as a service" APIs
- Risk: unreliable, TOS issues, rate limits
- cobalt.tools has an open API: https://cobalt.tools

### C. Tunnel/proxy through device
- Run a local HTTP server on the device that proxies through the WebView
  network stack (using Chromium's QUIC)
- Complex, requires background service with listening socket

### D. YouTube Music API (music.youtube.com)
- Some clients get non-rqh=1 URLs via music.youtube.com endpoints
- Worth investigating before infrastructure work

## Recommendation
Option A: Deploy the FastAPI app on Railway or Fly.io (free tier available).
The app is already written and working. Deploy takes ~15 minutes.
Railway: railway.app — supports Python, free tier, non-GCP IPs.
