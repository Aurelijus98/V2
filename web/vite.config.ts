import { defineConfig } from 'vite';
import { fileURLToPath } from 'node:url';
const target = process.env.API_URL || 'http://localhost:8080';
const proxy = { '/api': target, '/uploads': target, '/tiles': target };
export default defineConfig({
  base: './',
  // dev: API_URL=http://localhost:3001 (API with SERVE_UPLOADS=1) or the docker web container (8080)
  server: { proxy },
  preview: { proxy },
  build: { target: ['es2020', 'safari15'], chunkSizeWarningLimit: 1200,
    rolldownOptions: { input: { main: fileURLToPath(new URL('./index.html', import.meta.url)), privacy: fileURLToPath(new URL('./privacy.html', import.meta.url)) },
      // MapLibre in its own long-cached chunk: app updates do not make returning visitors download it again
      output: { manualChunks: (id: string) => (/node_modules[\\/]maplibre-gl[\\/]/.test(id) ? 'maplibre' : undefined) } } },
});
