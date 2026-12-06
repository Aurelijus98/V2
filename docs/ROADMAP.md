# VeroMaps roadmap and stack decisions

Everything we host is open source and runs in Docker on our own server (Google Cloud VM), so costs stay flat as we grow.

## Now: one Flutter app for web, Android (APK) and iOS
The whole app moves to **Flutter** (one codebase: web, Android, iOS). This is the first job; new features are built in Flutter.
- **App UI in Flutter**: feed, place card, comments, upload, navigation panels, chat, profile.
- **The 3D globe stays our MapLibre GL JS engine** (terrain, day/night, 3D landmarks), embedded in the Flutter app: a WebView on Android/iOS and an HTML view on web, talking to Flutter through a small message bridge.
  - Why: MapLibre Native (what the Flutter map plugins use on phones) has no globe or 3D terrain yet, so a fully native map would lose the look of the app.
  - The bridge lets us swap in a native map later without touching the rest of the app.
- **Builds**: GitHub Actions builds the web app (GitHub Pages), an Android APK (download from the run) and an iOS build. Installing on an iPhone needs an Apple developer account (TestFlight).
- **Native extras Flutter unlocks**: background GPS, push notifications, the camera, share sheets.

## Next, in Flutter
1. **Chat screen** (Matrix): direct messages, official city/topic channels, friend groups. The server side is done (`api/chat.js`, `synapse` in compose).
2. **Tesla-style driving view**:
   - a 3D car model (GLB) instead of the dot, an almost-3D camera that pulls back at motorway speed and zooms in before turns;
   - a smooth position between GPS fixes;
   - exact speed limits: the posted limit from OpenStreetMap, otherwise the country's rules for the road type (motorway, rural road, built-up area, living street, parking area) and the vehicle (car, camper, truck, motorcycle, moped), including limits that depend on the time of day or the season (for example Lithuanian motorways: 130 km/h in summer, 110 km/h from November to March).
3. **Address and place search**: Photon (see geocoding below).

## Geocoding (address search)
- **Photon** (komoot, OpenStreetMap data), self-hosted with a regional extract (Lithuania / Europe): fast search-as-you-type, small server.
- **Later, if we grow a lot: Pelias.** It is better (several data sources, house numbers, global quality) but needs Elasticsearch and a big server, which is too expensive for now.

## Server stack (best open-source choice per job)
| Priority | Tool | What for | Status |
|---|---|---|---|
| Done | **PostGIS** | places, users, votes, comments | running |
| Done | **Valhalla** | routes by car, camper, truck, bike, on foot; speed limits | running (public server as fallback) |
| Done | **Traccar** | our own GPS server, live location sharing | running |
| Done | **Gorse** | "For you" feed recommendations | running |
| Done | **Synapse (Matrix)** | DMs, city/topic channels, friend groups | server done, chat screen next |
| Day 1 | **Valkey** (open Redis) | shared cache for the API and Gorse when we run several API servers | planned |
| Day 1 | **imgproxy** | photo resizing on the fly, EXIF stripping (today: sharp at upload) | planned |
| Day 1 | **ntfy** + **Matrix Sygnal** | push notifications: messages, comments, GPS events (Android without Google services too; iOS through Apple APNs) | planned, needs the Flutter app |
| Day 1 | **GlitchTip** | crash and error reports from phones and the server (open Sentry alternative) | planned |
| Day 1 | **Uptime Kuma** + **Beszel** | is every service up; server CPU / RAM / disk | planned |
| Day 1 | **pgBackRest** → Google Cloud Storage | database backups every few minutes (lose at most minutes if the server dies) | planned |
| Stage 2 | **Photon** | address search | planned |
| Stage 2 | **Umami** | privacy-friendly usage statistics (no cookies, no consent banner) | planned |
| Stage 2 | **Headscale** + WireGuard | private network for admin panels (database, Traccar, Gorse, Synapse admin) and field GPS devices | planned |
| Stage 2 | **Keycloak** (or Ory Kratos) | real accounts: passkeys, Google / Apple sign-in, one login for the app and Matrix (OIDC). If the backend moves to Supabase, use Supabase Auth instead | planned |
| Stage 2 | **SigLIP / CLIP** (ONNX Runtime or Ollama) | upload check: NSFW, spam, hate symbols; the same pass suggests tags (forest, lake, abandoned building, café) that feed Gorse | planned (better than NudeNet, which only catches nudity) |
