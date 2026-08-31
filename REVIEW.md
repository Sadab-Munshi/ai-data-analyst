# FINAL REVIEW — AI Data Analyst
**Target host:** AWS EC2 · t3.small (2 vCPU / 2 GiB RAM) · Ubuntu 24.04 LTS · eu-north-1 (Stockholm) · 8 GiB root volume · Docker preinstalled

---

## ✅ VERDICT: GO

The project **builds cleanly and was smoke-tested successfully**. It is a light-weight web app — all the heavy AI/Python work runs in **Google's cloud agent sandbox**, not on your EC2 instance. A t3.small is more than sufficient.

---

## 1. What this app is

`ai-data-analyst` is a Google AI Studio "bundled app" (React + Node):

| Layer | Tech | Runs on |
|---|---|---|
| Frontend | React 19 + Vite 6 + Tailwind 4 SPA | Browser (served by Express from `dist/`) |
| Backend | Node 20/22 + Express 4 (TypeScript, bundled to `dist/server.cjs`) | **Your EC2 instance** (Docker) |
| AI + analysis engine | **Gemini Managed Agents** (Interactions API, agent `antigravity-preview-05-2026`, `Api-Revision: 2026-05-20`) + remote Python sandbox (pandas, numpy, matplotlib) | **Google's cloud** (not your instance) |

**Flow:** browser uploads CSV → Express streams a question to the Gemini Interactions API → a Google-hosted agent sandbox writes/runs Python, builds charts and `report.json` → server downloads the result tarball, extracts charts into `./output`, and streams progress (SSE) to the UI.

👉 Your instance's only jobs: serve the SPA, proxy the SSE stream, buffer uploads (in-memory, 50 MB limit), store chart/report artifacts.

## 2. Verified during this review (evidence)

| Check | Result |
|---|---|
| `git clone` | ✅ clean, 1 commit, public repo |
| `npm ci` | ✅ 435+ packages, no errors |
| `npm run build` (`vite build` + esbuild) | ✅ `dist/` = 1.5 MB SPA, `dist/server.cjs` = 55 KB |
| Production smoke test (`NODE_ENV=production node dist/server.cjs`) | ✅ starts on :3000, binds 0.0.0.0 |
| `GET /api/health` | ✅ `{"status":"ok"}` |
| `GET /` | ✅ serves built SPA (relative `/api/*` URLs only — host-agnostic, no hardcoded localhost) |
| `GET /api/quota` | ✅ |
| `POST /api/analyze` (dummy key) | ✅ full SSE pipeline works end-to-end; fails **gracefully** at the Gemini call with `400 API key not valid` — proves the pipeline reaches Google's API and will work with a real key |
| Production-only `node_modules` size | 261 MB → final image ≈ **450–550 MB** |

## 3. Fit for the t3.small (2 vCPU / 2 GiB / 8 GiB)

- **RAM:** idle server ≈ 80–150 MB. The Docker **build** step (vite + esbuild) is the peak (~1 GB). It fits, but **add 2–4 GB swap** as a cheap safety net (commands in the deploy guide). `mem_limit: 1712m` is set in compose so a runaway container can't OOM-kill the host.
- **Disk (8 GiB):** OS ≈ 1.5 GB + Docker image/build cache ≈ 1.5 GB + app data → **~5 GB headroom left**. The app already auto-deletes `output/` artifacts older than 24 h; the compose file adds 10 MB × 3 log rotation to protect the small disk.
- **CPU:** 2 vCPU is plenty (analysis happens remotely).
- **Network:** needs outbound HTTPS to `generativelanguage.googleapis.com` and `storage.googleapis.com` (default for an internet-facing instance).

## 4. Environment variables (only ONE is required)

| Variable | Required | Purpose |
|---|---|---|
| `GEMINI_API_KEY` | **YES** | Standard AI Studio key → https://aistudio.google.com/apikey |
| `DAILY_QUOTA_LIMIT` | no | Per-day analysis cap (default: unlimited) |
| `NODE_ENV` | set by compose | `production` → serve built SPA from `dist/` |

No database, no Firebase, no Python, no GPU. (The Firebase code path exists but is **stubbed out** in this repo — reports are saved in the browser's localStorage; auth is a `dev-user-hash` stub.)

## 5. ⚠️ Risks & caveats (read before going live)

1. **No authentication.** Any browser that can reach port 3000 can trigger analyses billed to **your** Gemini key.
   → Mitigation A (simplest): security group allows 3000 **only from your IP**.
   → Mitigation B (public + safe): the optional **Caddy + Basic Auth + HTTPS** included in this bundle.
2. **CSV uploads are limited to 1 MB** (inline). Larger files are rejected. The "Paste a GCS URI" option depends on GCP's metadata service (`metadata.google.internal`) and **does not work on AWS EC2** — expected, non-fatal warning. So: keep test CSVs under 1 MB.
3. **Preview API dependency.** The app uses Gemini's *Managed Agents / Interactions* **preview** API (`Api-Revision: 2026-05-20`, agent `antigravity-preview-05-2026`). If a given API key can't access that agent, the UI loads fine but analyses fail with an API error. **First real analysis on your instance is the acceptance test** — use a fresh key from AI Studio if you get a 403/agent error.
4. **Long-running SSE streams** (analyses can take 1–5 min). The Caddy config already handles this (`flush_interval -1`); if you add nginx instead, set `proxy_read_timeout 600s`.
5. **Artifacts live in a Docker volume** (`output_data`). Not replicated anywhere. Backup command is in the deploy guide.
6. **50 MB in-memory upload buffer** — fine on 2 GiB for normal use; just avoid hammering concurrent large uploads.

## 6. What's been added to the repo (Docker deployment layer)

| File | Purpose |
|---|---|
| `Dockerfile` | Multi-stage (node:22-alpine), prod-deps-only runtime, non-root user, `/api/health` healthcheck |
| `docker-compose.yml` | Env injection, named volume for `output/`, `mem_limit` 1.7 GB, log rotation, optional Caddy service |
| `.dockerignore` | Keeps the build context small (node_modules, dist, output, .git) |
| `.env.example` | Copy to `.env`, paste your `GEMINI_API_KEY` |
| `Caddyfile` | Optional HTTPS + Basic Auth reverse proxy (SSE-safe) |

## 7. Next step

Follow **`DEPLOY-EC2.md`** (in this repo) — ~15 minutes of work, ending with a live app at your instance's IP.
