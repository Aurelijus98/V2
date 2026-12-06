# Terra: discover secret places and their stories

People share photos of places (especially hidden ones) along with their history. Others scroll through them in a **feed** or explore them on the **3D globe**, upvote them, comment and share them.

## Social features
- **Feed** (`?view=feed`): vertical, reels-style scrolling. Sort by 🔥 Hot / ✨ New / 🏆 Top / 📍 Near me, and filter by category (Secret, History, Nature, Viewpoint, Abandoned, Water, Urban). Loads more as you scroll; double-tap a photo to upvote ▲.
- **Votes** ▲▼ and **comments**: optimistic UI, synced between the feed and the detail panel.
- **Secret spots** 🤫: the public sees only an approximate location (shifted 150–400 m); only the author sees the exact one, and the Directions link is hidden.
- **Story & history**: long text (up to 5000 characters). Sample spots include Wikipedia intros.
- **Reports** ⚑ go to the `reports` table for moderation.
- **Accounts (MVP):** a guest account per device (bearer token; only its sha256 is stored in the DB) plus a display name. The same `users` table can later be linked to passkeys or Google/Apple sign-in.
- **API:** `GET /api/feed?sort=hot|new|top|near&category=&lat=&lon=&offset=`, `POST /api/spots/:id/vote {value}`, `GET|POST /api/spots/:id/comments`, `POST /api/auth/guest`, `PATCH /api/me`, `POST /api/report`.
- Without a server (GitHub Pages), everything works in **offline mode**: votes, comments and photos are stored on the device.


A photo-sharing globe in the spirit of veromaps.com: a realistic Earth (real sun, day/night, city lights, yesterday's clouds, 3D buildings) where anyone can pin photos to places.

## Stack and why
| Layer | Choice | Why |
|---|---|---|
| Globe/map | **MapLibre GL JS v5** (globe projection) | open source, WebGL, globe + 3D buildings + terrain, no vendor lock-in |
| Earth look | own **WebGL shader** (day/night, clouds, sun glint, twilight) | ~1 ms per frame on the GPU instead of millions of pixels on the CPU |
| Photo markers | MapLibre **symbol layers + clustering** (GPU, no DOM) | smooth with thousands of photos; clusters show the newest photo plus a count |
| Frontend | **Vite + TypeScript**, vanilla, PWA (manifest + service worker) | small bundle (~37 kB app + MapLibre), installable on iOS and Android, tile cache |
| API | **Node 22 + Fastify + sharp** | fast; EXIF rotation; **strips EXIF/GPS** from public files; webp 2048 px + 256 px thumbnail; dominant colour |
| DB | **PostGIS** | spatial index; ready for bbox, nearby and heat-map queries |
| Tiles at scale | **Martin** (`spots_mvt` function → `/tiles/spots`) | vector tiles for millions of photos |
| Serving | **nginx**: SPA + `/api` + `/tiles` + `/uploads` (immutable cache) | one origin, no CORS |

deck.gl was dropped on purpose: native MapLibre layers cover everything here, and dropping deck.gl saves ~1.2 MB of JS (performance first). It can be added back for special layers (arcs, heat maps).

## Basemap: Protomaps
Labels, roads and 3D buildings come from **Protomaps** (OSM; buildings use `height`/`min_height`). Configure one of these at build time:
- `VITE_PROTOMAPS_KEY`: free key from https://protomaps.com/account (restrict it to your domain). In GitHub: Settings → Secrets and variables → Actions → **Variables** → `PROTOMAPS_KEY`.
- `VITE_PMTILES_URL`: your own `.pmtiles` file (Cloudflare R2/S3 with CORS), e.g. `pmtiles extract https://build.protomaps.com/<YYYYMMDD>.pmtiles europe.pmtiles --bbox=...`.
- `VITE_PROTOMAPS_TILEJSON`: e.g. Martin serving a PMTiles file (`/tiles/<name>`).
With none of these set, OpenFreeMap is used as a fallback so the site never breaks.

## 3D landmarks and objects (scalable)
- **Registry:** `web/public/landmarks.json`. Each entry is `{id, name, lon, lat, model, scale, rotation, minzoom}`. To add a landmark, add a line and put the `.glb` file in `web/public/models/`; no code changes are needed.
- **Loader** (`src/three/landmarks.ts`, three.js MapLibre custom layer):
  - Only models inside the camera bounds and at zoom ≥ `minzoom` are loaded (LOD); they fade in over 0.8 zoom levels.
  - At most 6 models are held in memory (LRU + `dispose`).
  - three.js is downloaded only when the first model enters the view, so the globe view pays nothing for it.
  - Lighting follows the time slider: Sun from our own sun calculation, Moon (direction and phase) from SunCalc.
- **Example model:** `scripts/make-stonehenge.mjs` generates a low-poly Stonehenge (CC0, 1 draw call).
- **Photorealistic (every city and landmark in the world):** set `VITE_GOOGLE_MAPS_KEY` (Google Map Tiles API). A **3D** button appears; deck.gl Tile3DLayer is loaded only when that button is turned on, and the regular extrusions are hidden while it is on.
- OSM 3D buildings (Protomaps) cover the rest; `building:part=no` outlines are filtered out, so the Eiffel Tower appears as its parts instead of a box.
- Photo pins use MapLibre's native clustering (Supercluster in a web worker) with GPU symbols.
- Photos store `taken_at` (EXIF). The time slider shows a mark for the photo's capture time, and **🕐** sets the sun to that moment.

## Run (everything in Docker)
```bash
docker compose up -d --build      # http://localhost:8080
```
On first start the API seeds 20 sample spots (Wikimedia Commons photos).

## Development
```bash
docker compose up -d db
cd api && npm i && DATABASE_URL=postgresql://terra:terra@localhost/terra SERVE_UPLOADS=1 SEED=1 node server.js
cd web && npm i && API_URL=http://localhost:3001 npm run dev
```
(For local dev the db service needs `ports: ["5432:5432"]`.)

## Static site (no server)
`web/` builds into a static site. With no API it switches to **offline mode** automatically: sample spots come from Wikimedia, and new photos are stored on the device (IndexedDB). This works for a quick look on a phone through GitHub Pages; see `.github/workflows/pages.yml`.

## Features
- Globe that spins slowly when idle; real day/night by date and time (slider, ▶, Now); live updates every minute.
- Tap a photo to open a bottom sheet (phone) or side panel (desktop): progressive loading (colour → thumbnail → full image), Fly there, Share (native share sheet), Directions.
- **＋ Add a photo:** reads GPS from EXIF; without GPS you tap the globe; the pin can be dragged; the image is resized in the browser before upload (fast on mobile data).
- Deep links: `?spot=<id>`, camera `#at=zoom/lat/lon/bearing/pitch`, time `?t=2026-06-21T20:00Z`.
- Safe areas (notch), touch rotate/tilt, PWA install, offline tile cache.

## API
- `GET /api/spots` → GeoJSON (ETag/304)
- `GET /api/spots/:id`
- `POST /api/spots` multipart: `title, description, author, lat, lon, photo` (rate limit 20/h/IP, 20 MB)
- `GET /tiles/spots/{z}/{x}/{y}` (Martin MVT)

## Next steps (product)
1. Accounts (passkeys/OAuth), profiles, likes, comments, collections/trips.
2. Moderation: the `hidden` column, reports, automatic NSFW check.
3. Object storage (S3/R2) + CDN with an image resizer; AVIF.
4. Viewport loading through Martin tiles once there are more than ~50k photos.
5. Native apps with Capacitor, using the same codebase.
