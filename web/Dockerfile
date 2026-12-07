FROM node:24-slim AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
# Basemap / 3D keys are baked in at build time: docker compose build --build-arg VITE_PROTOMAPS_KEY=...
ARG VITE_PROTOMAPS_KEY VITE_PMTILES_URL VITE_PROTOMAPS_TILEJSON VITE_GOOGLE_MAPS_KEY
RUN npm run build

FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
