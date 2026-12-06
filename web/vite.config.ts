import { defineConfig } from 'vite';
import { fileURLToPath } from 'node:url';
const target = process.env.API_URL || 'http://localhost:8080';
const proxy = { '/api': target, '/uploads': target, '/tiles': target };
export default defineConfig({
  base: './',
  // dev: API_URL=http://localhost:3001 (api su SERVE_UPLOADS=1) arba docker web (8080)
  server: { proxy },
  preview: { proxy },
  build: { target: ['es2020', 'safari15'], chunkSizeWarningLimit: 1200,
    rollupOptions: { input: { main: fileURLToPath(new URL('./index.html', import.meta.url)), privacy: fileURLToPath(new URL('./privacy.html', import.meta.url)) },
      output: { manualChunks: { maplibre: ['maplibre-gl'] } } } },
});
