# VeroMaps roadmap and stack decisions

Everything we host is open source and runs in Docker on our own server (Google Cloud VM), so costs stay flat as we grow.

## Now: one Flutter app for web, Android (APK) and iOS
The whole app is moving to **Flutter** (one codebase: web, Android, iOS), in `app/`. New features are built in Flutter.
- **The 3D globe stays our MapLibre GL JS engine** (terrain, day/night, 3D landmarks), embedded in the Flutter app: a WebView on Android/iOS and an HTML view on web, talking to Flutter through a small message bridge (`web/src/embed.ts`).
  - Why: MapLibre Native (what the Flutter map plugins use on phones) has no globe or 3D terrain yet, so a fully native map would lose the look of the app.
  - The bridge lets us swap in a native map later without touching the rest of the app.
- **Done in Flutter** (look and features from the old VeroMaps):
  - home page (veromaps.com idea, the same as the website's welcome page): hero with the globe bot, photo prints of real places, skyline, live phone preview, how it works, features, “Add a photo”; EN/LT, light/dark; shown on the first start and from ▦ → About VeroMaps or the logo;
  - bottom bar: ▦ menu · Explore · Map · Chat · Profile;
  - Map: search (our places + Photon), weather chip, toolbar (layers, 3D, show/hide photos, my location, more), ＋;
  - ＋ menu: Add Spot (photo, GPS from EXIF, story, category, secret spot), Add Pin, Park Car (meter countdown), Suggest a place / Report a map error (in-app form → our server, for moderators);
  - full weather panel (Open-Meteo): hourly, 24 h chart, 10 days, wind, pressure, UV, visibility, sun, moon, air quality, pollen;
  - Explore: For You (feed), official Groups (by theme, each with its chat channel), Saved;
  - Chat (Matrix): city and topic channels, direct messages (“Message” under a comment), private friend groups, invitations;
  - Profile (name, pins, parked car) and the side menu (About, Contact, Privacy, Sources & licences, Get the app).
- **Builds**: GitHub Actions builds the web app (GitHub Pages → `/app/`), an Android APK (release `app-latest`) and an iOS build. Installing on an iPhone needs an Apple developer account (TestFlight).

## Next, in Flutter
1. **Tesla-style driving view**:
   - done: 3D vehicle models (GLB: car, camper, truck, motorcycle) instead of the dot, a camera that pulls back at motorway speed and zooms in before turns, a smooth position between GPS fixes;
   - done – exact speed limits (more countries can be added to `web/src/nav/limits.ts`): the posted limit from OpenStreetMap, otherwise the country's rules for the road type (motorway, expressway, dual carriageway, rural road, built-up area, living street; parking areas are marked and take the limit from signs) and the vehicle (up to 3.5 t, over 3.5 t, over 7.5 t), including limits that depend on the time of day or the season (for example Lithuanian motorways: 130 km/h in summer, 110 km/h from November to March).
2. **Push notifications** (ntfy + Matrix Sygnal): new messages, replies, parking meter reminders when the app is closed.
3. **Following**: follow people and see their new places in Explore.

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
| Done | **Synapse (Matrix)** | DMs, city/topic channels, friend groups | running, chat in the app |
| Day 1 | **Valkey** (open Redis) | shared cache for the API and Gorse when we run several API servers | planned |
| Day 1 | **imgproxy** | photo resizing on the fly, EXIF stripping (today: sharp at upload) | planned |
| Day 1 | **ntfy** + **Matrix Sygnal** | push notifications: messages, comments, GPS events (Android without Google services too; iOS through Apple APNs) | planned, needs the Flutter app |
| Day 1 | **GlitchTip** | crash and error reports from phones and the server (open Sentry alternative) | planned |
| Day 1 | **Uptime Kuma** + **Beszel** | is every service up; server CPU / RAM / disk | planned |
| Day 1 | **pgBackRest** → Google Cloud Storage | database backups every few minutes (lose at most minutes if the server dies) | planned |
| Stage 2 | **Photon** (self-hosted) | address search | the app uses the public Photon now; own server when traffic grows |
| Stage 2 | **Umami** | privacy-friendly usage statistics (no cookies, no consent banner) | planned |
| Stage 2 | **Headscale** + WireGuard | private network for admin panels (database, Traccar, Gorse, Synapse admin) and field GPS devices | planned |
| Stage 2 | **Keycloak** (or Ory Kratos) | real accounts: passkeys, Google / Apple sign-in, one login for the app and Matrix (OIDC). If the backend moves to Supabase, use Supabase Auth instead | planned |
| Stage 2 | **SigLIP / CLIP** (ONNX Runtime or Ollama) | upload check: NSFW, spam, hate symbols; the same pass suggests tags (forest, lake, abandoned building, café) that feed Gorse | planned (better than NudeNet, which only catches nudity) |
