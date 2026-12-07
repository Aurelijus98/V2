# Terra: discover secret places and their stories

People share photos of places (especially hidden ones) along with their history. Others scroll through them in a **feed** or explore them on the **3D globe**, upvote them, comment and share them.

## Social features
- **Feed** (`?view=feed`): vertical, reels-style scrolling. Sort by ✨ For you (default, personal recommendations; see below) / 🔥 Hot / 🆕 New / 🏆 Top / 📍 Near me, and filter by category (Secret, History, Nature, Viewpoint, Abandoned, Water, Urban). Loads more as you scroll; double-tap a photo to upvote ▲.
- **Votes** ▲▼ and **comments**: optimistic UI, synced between the feed and the detail panel.
- **Secret spots** 🤫: the public sees only an approximate location (shifted 150–400 m); only the author sees the exact one, and the Directions link is hidden.
- **Story & history**: long text (up to 5000 characters). Sample spots include Wikipedia intros.
- **Reports** ⚑ go to the `reports` table for moderation.
- **Accounts (MVP):** a guest account per device (bearer token; only its sha256 is stored in the DB) plus a display name. The same `users` table can later be linked to passkeys or Google/Apple sign-in.
- **API:** see [API](#api) below.
- Without a server (GitHub Pages), everything works in **offline mode**: votes, comments and photos are stored on the device.


A photo-sharing globe in the spirit of veromaps.com: a realistic Earth (real sun, day/night, city lights, yesterday's clouds, 3D buildings) where anyone can pin photos to places.

## Stack and why
| Layer | Choice | Why |
|---|---|---|
| Globe/map | **MapLibre GL JS v5** (globe projection) | open source, WebGL, globe + 3D buildings + terrain, no vendor lock-in |
| Earth look | own **WebGL shader** (day/night, clouds, sun glint, twilight) | ~1 ms per frame on the GPU instead of millions of pixels on the CPU |
| Photo markers | MapLibre **symbol layers** on **vector tiles clustered in PostGIS** (GPU, no DOM) | the phone loads only what is on screen (a few KB per tile), whatever the total number of spots; clusters show the newest photo plus a count |
| Frontend | **Vite 8 (Rolldown) + TypeScript 7**, vanilla, PWA (manifest + service worker) | sub-second builds; assets precompressed (Brotli + gzip); installable on iOS and Android; capped tile and photo caches |
| API | **Node 24 LTS + Fastify 5 + sharp** | fast; EXIF rotation; **strips EXIF/GPS** from public files; WebP 2048 px + 1080 px (feed) + 256 px thumbnail; dominant colour; in-memory caches with request coalescing |
| DB | **PostGIS**, schema in `api/migrations` (applied at API start) | every feed sort and map tile is an index scan: same speed at 200 k or 2 M spots |
| Spot tiles | `spots_tile(z,x,y)` in PostGIS → API `/tiles/spots/{z}/{x}/{y}` | grid clustering + merge pass, Web Mercator column with its own index |
| Serving | **nginx**: SPA + `/api` + `/tiles` + `/uploads`, shared cache for tiles and feed pages | one origin, no CORS; ~110 k cached requests/s on 4 cores |
| Basemap (optional) | **Martin** serving your own `.pmtiles` (compose profile `basemap`) | no per-request basemap bills |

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
- Photo pins are GPU symbols on vector tiles clustered in PostGIS (offline mode: MapLibre's GeoJSON clustering in a web worker). Nothing clusters on the main thread.
- Photos store `taken_at` (EXIF). The time slider shows a mark for the photo's capture time, and **🕐** sets the sun to that moment.

## Run (everything in Docker)
```bash
docker compose up -d --build      # http://localhost:8080
```
On start the API applies any new files in `api/migrations/` (in order, once each, safe with several API instances), then on first start seeds 20 sample spots (Wikimedia Commons photos). To change the schema, add a new numbered `.sql` file; never edit one that has already run.

## GPS and navigation (no Google)
**Directions** opens navigation inside the app, on our own 3D map:
- the route is drawn on the map (dotted when walking), with walk / bike / drive and the time, distance and arrival time;
- **Start** follows the phone's GPS: the next turn is shown at the top, with optional voice guidance; the screen stays on;
- **driving view**: a 3D model of your vehicle (car, camper, truck or motorcycle) instead of the dot, moving smoothly between GPS fixes; the camera pulls back and tilts at motorway speed, comes closer before turns, and the brake lights glow when you slow down; drag the map to look around, **Re-center** to follow again;
- leaving the route recalculates it; on arrival you get a message and the place's card;
- **vehicles**: car, motorcycle, moped, camper and truck (height, width, length, weight, axle load, hazardous goods), so low bridges, weight limits and truck bans are avoided; bike types (hybrid, road, mountain, e-bike); avoid tolls, motorways, ferries or unpaved roads;
- the route summary shows border crossings, ferries, tolls, vignette countries, motorways and time-restricted roads; while driving: the speed limit (red when you are faster), lane arrows and a notice at each border;
- **speed limits**: the posted limit from OpenStreetMap, including limits for trucks (`maxspeed:hgv`), limits by time of day, weekday, season, vehicle weight or rain (`maxspeed:conditional`) and forward/backward limits; where no sign is mapped, the country's default for the road type (built-up area, outside built-up areas, dual carriageway, expressway, motorway, living street) and the vehicle (up to 3.5 t, over 3.5 t, over 7.5 t) is shown with the flag and the road type under the sign, including seasonal and time rules (Lithuanian motorways 110 km/h from November to March, Dutch motorways 100 km/h from 06:00 to 19:00). Country defaults so far: LT, LV, EE, PL, DE, NL, AT, CH, FR, IT, ES, GB (mph in GB and the US); elsewhere only mapped signs are shown. Road tags come from the Overpass API (`VITE_OVERPASS_URL` to use your own); rules and tests: `web/src/nav/limits.ts`, `npm test`;
- **long walks and bike tours** (hundreds or thousands of km) are planned in stages, so the router's per-request distance limit does not block them;
- **no route** (another continent, an island, open sea) shows why, the distance and direction in a straight line, the flight time, and **✈ Fly there** on the globe.

Routes come from **Valhalla** (open source, OpenStreetMap data):
- `docker compose --profile routing up -d` runs our own router, served at `/route`;
- choose the area with `ROUTING_PBF` (a Geofabrik `.osm.pbf` URL; default: Lithuania);
- without it, or for the static site, the app uses the public FOSSGIS Valhalla (the router openstreetmap.org uses), fine for small traffic;
- `VITE_ROUTING_URL` sets any other Valhalla URL.

**Traccar** (open-source GPS tracking server, in compose by default) is our own GPS backend:
- while navigating, the phone sends its position to the API, which passes it to Traccar (OsmAnd protocol);
- every user is one Traccar device, named after them, with an id derived from a hash of the user id;
- **Share live location** gives a link `?follow=<token>` (valid 2 h): whoever opens it sees you live on the map, with your trail, and can navigate to you; ending navigation stops sharing;
- Traccar data is kept in its own `traccar` database on the same Postgres;
- its admin UI is at http://127.0.0.1:8082 on the server (SSH tunnel); log in with `TRACCAR_USER` / `TRACCAR_PASSWORD`;
- **set `TRACCAR_PASSWORD` in `.env` before the first start**: the API creates that admin account on the empty Traccar;
- port 5055 also accepts the free *Traccar Client* app (iOS/Android), for tracking in the background, which a web page cannot do;
- without Traccar (or in offline mode) navigation still works; only sharing is hidden.

API:
- `GET /api/gps/status`;
- `POST /api/gps/position {lat, lon, accuracy, speed, heading, t}` (signed in);
- `POST /api/gps/share {minutes}`, `DELETE /api/gps/share/:token`;
- `GET /api/gps/live/:token` → `{name, active, last, trail}`.

## Development
```bash
docker compose up -d db
cd api && npm ci && DATABASE_URL=postgresql://terra:terra@localhost/terra SERVE_UPLOADS=1 SEED=1 node server.js
cd web && npm ci && API_URL=http://localhost:3001 npm run dev
```
(For local dev the db service needs `ports: ["5432:5432"]`.)

## Static site (no server)
`web/` builds into a static site. With no API it switches to **offline mode** automatically: sample spots come from Wikimedia, and new photos are stored on the device (IndexedDB). This works for a quick look on a phone through GitHub Pages; see `.github/workflows/pages.yml`.

## Features
- Globe that spins slowly when idle; real day/night by date and time (slider, ▶, Now); live updates every minute.
- Tap a photo to open a bottom sheet (phone) or side panel (desktop): progressive loading (colour → thumbnail → full image), Fly there, Share (native share sheet), Directions (in-app navigation, see below).
- **＋ Add a photo:** reads GPS from EXIF; without GPS you tap the globe; the pin can be dragged; the image is resized in the browser before upload (fast on mobile data).
- Deep links: `?spot=<id>`, camera `#at=zoom/lat/lon/bearing/pitch`, time `?t=2026-06-21T20:00Z`.
- Safe areas (notch), touch rotate/tilt, PWA install, offline tile cache.

## "For you" feed (Gorse)
**Gorse** (open-source recommender, in compose by default) picks each person's feed:
- every place is a Gorse item with its category and region tags, so it can find similar places;
- it learns from likes ▲, comments, shares, opening a place, Directions / Fly and how long a card stayed on screen (6 s or more counts as interest; ▼ counts as not interested);
- signed in: personal recommendations; not signed in: recommendations from what you did in this session, kept on the phone; new and cold users get trending places;
- on first start the API copies all places, votes and comments into Gorse (once), then keeps it in sync;
- Gorse data is kept in its own `gorse` database on the same Postgres; its dashboard is at http://127.0.0.1:8088 on the server (SSH tunnel), log in with `GORSE_DASHBOARD_USER` / `GORSE_DASHBOARD_PASSWORD`;
- **set `GORSE_API_KEY` and `GORSE_DASHBOARD_PASSWORD` in `.env`**; tuning lives in `gorse/config.toml`;
- if Gorse is down, still learning or has nothing new, the feed continues with 🔥 Hot, so nobody sees an empty feed;
- the static site (offline mode) ranks For you on the phone (popularity, categories you like, places near the ones you watched, freshness, minus what you have already seen).

API:
- `POST /api/feed/foryou {cursor, limit, category, session}` → `{items, next, source}` (`session`: recent actions of a signed-out visitor);
- `POST /api/feed/events {events: [{type: read|open|share|navigate, id, value}]}` (signed in; `value` = seconds on screen);
- `GET /api/feed/status` → `{gorse}`.

## API
Public, cacheable by nginx and a CDN (no per-user data):
- `GET /tiles/spots/{z}/{x}/{y}`: Mapbox Vector Tile, layer `spots`; features `{n, id, thumb, color, count, ez}` (`count > 1` = cluster, `ez` = zoom that splits it)
- `GET /api/feed?sort=hot|new|top|near&category=&lat=&lon=&cursor=&limit=` → `{items, next}`; pass `next` back as `cursor` (keyset pagination)
- `GET /api/stats` → `{spots, categories: {category: count}}`
- `GET /api/search?q=&limit=` → `{items}` places by name (trigram index: prefix matches first, then closest spellings, then the most liked)

Per user (bearer token):
- `GET /api/me/votes?ids=a,b,c` → `{id: 1|-1}` (my votes for a feed page)
- `GET /api/spots/:id` (exact location and `my_vote` for its author)
- `POST /api/spots` multipart: `title, description, author, lat, lon, category, approx, taken_at, photo` (rate limit 20/h/IP, 20 MB)
- `POST /api/spots/:id/vote {value}`, `GET|POST /api/spots/:id/comments`, `POST /api/auth/guest`, `GET|PATCH /api/me`, `POST /api/report`
- `POST /api/map-report {kind: error|place, topic, name, note, lat, lon}` → a map error or a missing place for moderators (`map_reports` table)

## Performance at scale
Measured with 200,000 spots and 50,000 users in PostGIS 16 (4-core machine):

| | Before | Now |
|---|---|---|
| Map data on first load | whole table as one 64 MB GeoJSON (1.4 s in the DB), then clustered on the phone's main thread (50 k spots: 4.8 s frozen) | 4 tiles of 3–7 KB; clustering done in PostGIS; zoomed-in tiles < 1 ms |
| Feed page, Hot | 942 ms (re-ranked the whole table) | 0.3 ms (stored, indexed `hot` score) |
| Feed page 50+, any sort | grew with depth (OFFSET) | 0.2–0.4 ms (keyset cursor) |
| Near me | flat-map ordering in degrees | true distance on the sphere, from a geography index (~1–6 ms) |
| Cached tiles / feed via nginx | – | ~110 k requests/s |
| Uncached mix (feed + tiles + near), one Node process | – | ~5.5 k requests/s, 6 ms average |

## Scaling further (when you need it)
1. **Cloudflare in front** (free): HTTP/3, Brotli, global edge cache for tiles, feed pages and photos (the API already sends the right `Cache-Control`). Turn on the real-IP lines in `web/nginx.conf`.
2. **Photos on object storage + CDN** (Cloudflare R2 has no egress fees), so several API servers can share them; an image CDN can then also serve AVIF automatically.
3. **More API instances**: `docker compose up -d --scale api=3` works on one host today (nginx balances them). Across hosts, move rate limits to Redis/Valkey (`@fastify/rate-limit` supports it) and put PgBouncer in front of Postgres.
4. **Postgres**: read replica for feed/tiles when writes and reads compete; partition `votes` by month past ~100 M rows.
5. **MapLibre GL JS 6**: the globe code patches some MapLibre 5 internals (terrain cache, depth pass), so this upgrade needs a careful pass with visual checks.

## Messaging (Matrix)
**Synapse** (Matrix server, in compose by default) carries the app's chat:
- **direct messages**, **official channels** for cities and topics (`api/chat-channels.json`, created by the API through the `veromaps` bot), and **private friend groups** people create themselves;
- no room per photo: places keep their comments;
- login only through the app: the API gives signed-in users a short-lived JWT; no passwords, no open registration, no federation by default;
- only the bot can publish rooms or create `#aliases`, so nobody can make a fake "official" channel;
- chat ids are a hash of the user id (our internal ids stay private); renaming yourself in the app renames you in chat;
- **set `MATRIX_SERVER_NAME` (permanent, part of every chat id) and `MATRIX_JWT_SECRET` in `.env` before the first start**.

API: `GET /api/chat/status`, `POST /api/chat/login` → `{jwt, user_id}` (then `POST /_matrix/client/v3/login {type: "org.matrix.login.jwt", token}`), `GET /api/chat/channels`, `POST /api/chat/contact {comment_id}` → `{user_id, name}` (message a comment's author).

## The app (Flutter: web, Android, iOS)
`app/` is the VeroMaps app in Flutter – one codebase for the browser, Android and iPhone. The 3D globe is this website's map, embedded (`?embed=1`); everything around it is Flutter.
- **Home page** (`app/lib/ui/home.dart`): the veromaps.com landing page, shown on the first start (or with `?welcome`), then the map opens directly.
- **Web**: GitHub Pages builds it into `/app/` (e.g. https://aurelijus98.github.io/V2/app/).
- **Android**: every push to `main` builds an APK and publishes it as the release `app-latest` (`veromaps.apk`). Optional secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` give it a fixed signing key.
- **iOS**: built without signing on every push (an Apple developer account is needed to install it).
- **Server**: build with `--dart-define=API_BASE=https://your.server/` (Actions variable `API_BASE`). Without it the app runs in demo mode with the sample places, like the static site.
- Weather: Open-Meteo. Place search: Photon (`--dart-define=PHOTON_URL=…` for our own instance). Chat: our Matrix server (`MATRIX_PUBLIC_URL` if it is not behind the same address as the API).

```
cd app && flutter pub get && flutter run -d chrome --dart-define=MAP_URL=http://localhost:5173/
```

## Next steps
See [docs/ROADMAP.md](docs/ROADMAP.md): the move to one Flutter app (web, Android, iOS), the chat screen, the Tesla-style driving view, address search (Photon now, Pelias later) and the server stack plan.
