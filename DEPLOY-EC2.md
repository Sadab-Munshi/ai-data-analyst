# DEPLOY ON EC2 — AI Data Analyst
**Instance:** t3.small (2 vCPU / 2 GiB) · Ubuntu 24.04 · eu-north-1 · 8 GiB · Docker installed

Everything below is one SSH session from start to finish. ⏱ ~15 minutes (most of it the Docker build).

> The Docker files (`Dockerfile`, `docker-compose.yml`, `.env.example`, `Caddyfile`)
> **live in this repo** — you only ever need `git clone`. No uploading anything.

---

## Step 1 — Security group (AWS Console)
On the instance's security group, Inbound rules:

| Port | Purpose | Allowed from |
|---|---|---|
| 22 (SSH) | admin | your IP (or keep as-is) |
| **3000 (TCP)** | **app (test phase)** | **your IP only** (recommended) or 0.0.0.0/0 temporarily |

> If you enable the Caddy option (Step 6): add **80** and **443** from 0.0.0.0/0, then **remove** 3000.

## Step 2 — SSH in, sanity checks, add swap (recommended)
```bash
ssh ubuntu@<PUBLIC_IP>

# sanity: docker + compose v2
docker --version && docker compose version

# 2 GiB RAM is tight during the image build → add swap, sized to free disk space.
# NOTE: on an 8 GiB root volume the OS+Docker baseline is ~5.3 GB, so a 4 GB
# swapfile often does NOT fit. The block below picks 1 or 2 GB automatically.
# Also: if `df -h /` shows ~6.7 GB instead of ~7.7 GB, the filesystem was not
# extended to the full volume — run this first (safe no-op if already full size):
#   sudo growpart /dev/xvda 1 && sudo resize2fs /dev/xvda1
#   (use /dev/nvme0n1 / /dev/nvme0n1p1 if lsblk shows nvme instead of xvda)

sudo apt-get clean
AVAIL_GB=$(df --output=avail -k / | tail -1 | awk '{print int($1/1024/1024)}')
echo "Free space: ${AVAIL_GB} GB"
if [ "$AVAIL_GB" -ge 2 ]; then SWAP_GB=2; else SWAP_GB=1; fi
sudo fallocate -l ${SWAP_GB}G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
grep -q swapfile /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h          # confirm Swap is active
```

## Step 3 — Clone (that's it — Docker files are already inside)
```bash
cd ~
git clone https://github.com/Sadab-Munshi/ai-data-analyst.git
cd ai-data-analyst
cp .env.example .env
nano .env            # paste your key:  GEMINI_API_KEY=AIza...
```

## Step 4 — Build & start
```bash
docker compose up -d --build
```
First build on t3.small: **~3–6 minutes**. Watch it:
```bash
docker compose logs -f app
```
Expect: `Server running on http://localhost:3000`

## Step 5 — Verify ✅
```bash
curl -s http://localhost:3000/api/health     # → {"status":"ok"}
docker compose ps                            # app: healthy (after ~15 s)
```
Then in your browser: **http://\<PUBLIC_IP\>:3000**
- Upload a small CSV (**≤ 1 MB**)
- Ask a question, e.g. *"Summarize the key trends in this data."*
- You should see live tool calls, then the interactive report. **This first run is the acceptance test** (it exercises the Gemini Managed Agents preview API with your key).

## Step 6 — HTTPS + Basic Auth via Caddy (domain)
Caddy is already enabled in `docker-compose.yml`; the domain lives in `Caddyfile.example`.
The app has **no built-in auth** — the Basic Auth below is your guard.

```bash
# 1) create your local Caddyfile from the template
cp Caddyfile.example Caddyfile

# 2) generate a bcrypt hash for your password (edit the password first!)
docker run --rm caddy:2-alpine caddy hash-password --plaintext 'YourStrongPassword'
# → prints a  $2a$14$...  hash

# 3) put the hash into the Caddyfile (replace __PASTE_HASH__)
sed -i "s/__PASTE_HASH__/PASTE_THE_HASH_HERE/" Caddyfile
#    (or: nano Caddyfile)

# 4) start / restart and watch it get its certificate
docker compose up -d
docker compose logs -f caddy     # wait for "certificate obtained" / "Serving HTTPS"
```

Security group: allow **80 + 443** (Caddy), remove **3000** (the app is then
reachable only on the internal Docker network).

- The local `Caddyfile` (containing your hash) is gitignored — it never goes to GitHub.
- Test: `curl -I https://ai.data-analyst.sadablabs.qzz.io` → `401` (auth gate working);
  add `-u admin:YourStrongPassword` → `200`.
- Change password later: regenerate the hash, re-run step 3, then `docker compose restart caddy`.

## Day-to-day operations
```bash
cd ~/ai-data-analyst

docker compose logs -f app          # live logs
docker compose restart app          # restart
git pull && docker builder prune -af -q && docker compose up -d --build    # deploy updates (prune build cache FIRST — the 8 GiB disk can't hold old + new image + cache at once)
docker system df                    # disk usage of Docker
sudo df -h /                        # root volume
```
**Back up generated charts/reports** (stored in the `ai-data-analyst_output_data` volume):
```bash
docker run --rm -v ai-data-analyst_output_data:/data alpine tar czf - -C /data . \
  > ~/outputs-backup-$(date +%F).tgz
```

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `400 API key not valid` on analyze | wrong/expired key → paste a fresh one into `.env`, `docker compose up -d` |
| 403 / "agent" error on analyze | your key can't access the preview agent → create a new AI Studio key and retry |
| Analysis stalls, then stream dies | a reverse proxy cutting long SSE → with Caddy this is handled; with nginx set `proxy_read_timeout 600s` |
| Build OOM-killed on the instance | swap not active (`free -h`), or build on a bigger machine and `docker load` the image |
| Port 3000 already in use | container auto-increments to 3001 — kill the conflicting process instead |
| "File exceeds the 1MB inline limit" | by design — GCS-URI uploads don't work outside GCP; keep CSVs ≤ 1 MB |
| Disk filling up | `docker system prune -af`; old `output/` artifacts auto-delete after 24 h |
| `docker compose` not found | install compose plugin: `sudo apt install -y docker-compose-plugin` |

## Security reminder
If you ever ran with port 3000 open to the world **without** auth: rotate the `GEMINI_API_KEY` afterwards and enable the Caddy/Basic-Auth setup.
Never commit `.env` (it's in `.gitignore`) — only `.env.example` goes to GitHub.
