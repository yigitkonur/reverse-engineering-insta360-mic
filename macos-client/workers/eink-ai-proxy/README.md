# Mic Pro Studio — E-Ink AI Proxy (Cloudflare Worker)

Server-side proxy for Mic Pro Studio's **Prompt-to-E-Ink** generator (`E-Ink Studio → AI Generate`).

- Keeps `IMAGE_API_KEY` strictly inside Cloudflare Worker secrets (never embedded in the Mac app).
- Enforces **1 request per minute per IP** (`EINK_RATE_LIMITER` binding + isolate sliding window) with `429 Retry-After`.
- Wraps user prompts for crisp 6-color circular Spectra E-Ink artwork (`gpt-image-2.6-flare` / `gpt-image-2.6-sunburst`, `background: "transparent"`).
- Handles upstream quota exhaustion (`503`), `auth_unavailable` (`503`), timeouts (`504`), prompt rejections (`400`), and non-PNG payloads (`502`).

## Run Automated Mock Tests (Zero Dependencies)

```bash
node --test test/worker.test.mjs
```

## Deploy to Cloudflare Workers

```bash
npx wrangler secret put IMAGE_API_KEY
npx wrangler deploy
```

Then paste your deployed `https://micpro-eink-ai-proxy.<your-subdomain>.workers.dev` URL into **Mic Pro Studio → E-Ink Studio → AI Generate → Worker URL**.
