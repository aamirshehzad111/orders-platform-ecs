# syntax=docker/dockerfile:1

# ---- Build stage: install production dependencies only ----
FROM node:22-alpine AS builder
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force

# ---- Runtime stage: minimal image, non-root user ----
FROM node:22-alpine AS runtime
RUN apk upgrade --no-cache \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx \
    && rm -rf /usr/local/lib/node_modules/corepack /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg
ENV NODE_ENV=production PORT=3000
WORKDIR /app
# Code stays owned by root: the node user can run it but not change it.
COPY --from=builder /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
# The official image ships an unprivileged "node" user (uid 1000).
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 CMD ["node", "src/healthcheck.js"]
# Exec form so node is PID 1 and receives SIGTERM; server.js handles graceful shutdown.
CMD ["node", "src/server.js"]
