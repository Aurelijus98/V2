FROM node:24-slim
WORKDIR /app
ENV NODE_ENV=production
# Lockfile install: the same dependency versions every build
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund
COPY . .
ENV PORT=3001
# sharp encodes the three image sizes in parallel on libuv threads
ENV UV_THREADPOOL_SIZE=8
EXPOSE 3001
HEALTHCHECK --interval=10s --timeout=3s --start-period=20s CMD node -e "fetch('http://127.0.0.1:3001/api/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["node", "server.js"]
