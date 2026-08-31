# syntax=docker/dockerfile:1
# ─────────────────────────────────────────────────────────────
# AI Data Analyst — multi-stage production image
# Stage 1: build Vite frontend + esbuild server bundle
# Stage 2: minimal runtime (production deps only, non-root)
# ─────────────────────────────────────────────────────────────

FROM node:22-alpine AS builder
WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY . .
ENV NODE_ENV=production
RUN npm run build

FROM node:22-alpine AS runtime
ENV NODE_ENV=production
WORKDIR /app

# Production dependencies only (server.cjs keeps packages external)
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

# Build output (SPA + bundled server)
COPY --from=builder /app/dist ./dist
# Agent definition files (skills, AGENTS.md, requirements.txt) —
# the server reads ./agent at analyze time and ships it to the remote agent
COPY agent ./agent

RUN mkdir -p /app/output \
    && addgroup -S app && adduser -S app -G app \
    && chown -R app:app /app
USER app

EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:3000/api/health || exit 1

CMD ["node", "dist/server.cjs"]
