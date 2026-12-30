# Build context: repository root (needs public/models/birdnet-v2.4/labels.json and birdnet-v3.0/labels.json)
FROM node:22-bookworm-slim AS build
WORKDIR /app
COPY server/package.json server/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY server/tsconfig.json ./
COPY server/src ./src
RUN npm run build && npm prune --omit=dev

FROM node:22-bookworm-slim
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/dist ./dist
COPY --from=build --chown=node:node /app/package.json ./package.json
COPY --chown=node:node public/models/birdnet-v2.4/labels.json ./data/labels.json
COPY --chown=node:node public/models/birdnet-v3.0/labels.json ./data/labels-v3.json
COPY --chown=node:node public/models/birdnet-v3.0/v24-names.json ./data/v24-names.json
# Mount points for the named volumes, owned by uid 1000 (the `node` user). A new named
# volume copies the ownership of the image directory it is mounted over, so the SQLite
# file and backups are writable without the chown step in deploy/setup.sh (kept there
# for volumes created by older images).
RUN mkdir -p /data /backups && chown node:node /data /backups
USER node
EXPOSE 8010
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:8010/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "--disable-warning=ExperimentalWarning", "dist/main.js"]
