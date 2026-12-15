/**
 * Cloudflare Worker proxy for Mic Pro Studio's Prompt-to-E-Ink generator.
 *
 * - Keeps IMAGE_API_KEY strictly server-side (Cloudflare secret).
 * - Enforces 1 request / minute / IP via Cloudflare Rate Limiting binding + isolate fallback.
 * - Routes to OpenAI-compatible POST /v1/images/generations (e.g. cliproxyapi.endpoints.lol/v1).
 * - Wraps user prompts for crisp 6-color circular E-Ink artwork (Black, White, Red, Yellow, Blue, Green).
 */

const ALLOWED_MODELS = new Set([
  "gpt-image-2.6-flare",
  "gpt-image-2.6-sunburst",
  "gpt-image-2.5-flare",
  "gpt-image-2.5-sunburst",
  "gpt-image-2.6",
  "gpt-image-2.5",
]);

const STYLE_DIRECTIVES = {
  bold_icon: "bold flat vector icon, thick black outlines, crisp simple silhouette",
  minimal_badge: "minimalist Swiss graphic emblem, clean geometric shapes, bold contrast",
  retro_poster: "vintage screenprint poster art, flat bold color blocks, strong graphic contrast",
  pixel_art: "crisp 32-bit retro pixel art sprite, hard pixel edges, zero anti-aliasing blur",
};

const MAX_BODY_BYTES = 8192;
const MAX_PROMPT_CHARS = 400;
const PNG_MAGIC_BYTES = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Accept",
  "Access-Control-Expose-Headers": "Retry-After, X-RateLimit-Limit, X-RateLimit-Remaining",
};

function jsonResponse(status, body, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...CORS_HEADERS,
      ...extraHeaders,
    },
  });
}

function getClientIP(request) {
  const cfIP = request.headers.get("CF-Connecting-IP");
  if (cfIP && cfIP.trim()) return cfIP.trim();
  const xff = request.headers.get("X-Forwarded-For");
  if (xff && xff.trim()) return xff.split(",")[0].trim();
  return "unknown-ip";
}

function decodeBase64Bytes(b64) {
  const clean = b64.replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function isValidPNG(bytes) {
  if (!bytes || bytes.length < 32) return false;
  for (let i = 0; i < PNG_MAGIC_BYTES.length; i++) {
    if (bytes[i] !== PNG_MAGIC_BYTES[i]) return false;
  }
  return true;
}

export function buildEInkPrompt(userPrompt, styleKey) {
  const styleText = STYLE_DIRECTIVES[styleKey] || STYLE_DIRECTIVES.bold_icon;
  return [
    `Create a ${styleText} centered inside a circular badge composition.`,
    `Subject: ${userPrompt}.`,
    "Use ONLY bold, flat, high-contrast regions from a 6-color Spectra E-Ink palette (black, white, vivid red, vivid yellow, royal blue, forest green).",
    "Avoid tiny details, photorealistic gradients, or muddy gray shadows so it stays razor-sharp at 240x208 pixels.",
  ].join(" ");
}

/**
 * Strongly-consistent per-IP Durable Object enforcing strictly 1 request per window per IP.
 */
export class IpRateLimiter {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }

  async fetch(request) {
    const rawUrl = typeof request === "string" ? request : request.url;
    const url = new URL(rawUrl);
    const windowSec = Math.max(10, Number(url.searchParams.get("window") || this.env?.RATE_LIMIT_WINDOW_SECONDS || 60));
    const windowMs = windowSec * 1000;
    const now = Date.now();

    const lastAt = await this.ctx.storage.get("last_allowed_ms");
    if (typeof lastAt === "number" && now - lastAt < windowMs) {
      const remainingSec = Math.max(1, Math.ceil((windowMs - (now - lastAt)) / 1000));
      return new Response(
        JSON.stringify({ allowed: false, retryAfterSeconds: remainingSec }),
        { status: 200, headers: { "Content-Type": "application/json" } }
      );
    }

    await this.ctx.storage.put("last_allowed_ms", now);
    return new Response(
      JSON.stringify({ allowed: true, retryAfterSeconds: 0 }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  }
}

/**
 * Create a testable Worker handler with injectable fetchFn, nowFn, and per-isolate fallback rate limiter.
 */
export function createWorkerHandler({ fetchFn = fetch, nowFn = () => Date.now() } = {}) {
  // Per-isolate fallback limiter (used in local dev/tests and as an extra guard alongside Durable Object)
  const fallbackWindows = new Map();

  async function checkRateLimit(ip, env) {
    const windowSec = Math.max(10, Number(env?.RATE_LIMIT_WINDOW_SECONDS || 60));
    const windowMs = windowSec * 1000;

    // 1. Strongly-consistent Durable Object per-IP limiter (strict 1 req/min/IP globally)
    if (env?.RATE_LIMITER_DO && typeof env.RATE_LIMITER_DO.idFromName === "function") {
      try {
        const stub = env.RATE_LIMITER_DO.get(env.RATE_LIMITER_DO.idFromName(`eink:${ip}`));
        const res = await stub.fetch(new Request(`https://rate-limiter.internal/check?window=${windowSec}`));
        if (res.ok) {
          const outcome = await res.json();
          return {
            allowed: Boolean(outcome.allowed),
            retryAfterSeconds: Number(outcome.retryAfterSeconds || windowSec),
          };
        }
      } catch {
        // Fall through to secondary limiters if DO binding throws unexpectedly
      }
    }

    // 2. Optional Cloudflare Workers Rate Limiting binding
    if (env?.EINK_RATE_LIMITER && typeof env.EINK_RATE_LIMITER.limit === "function") {
      try {
        const outcome = await env.EINK_RATE_LIMITER.limit({ key: `eink:${ip}` });
        if (!outcome.success) {
          return { allowed: false, retryAfterSeconds: windowSec };
        }
      } catch {
        // Fall through to isolate limiter if binding throws unexpectedly
      }
    }

    // 3. Isolate sliding-window check (strictly 1 request per window per IP)
    const now = nowFn();
    const lastAt = fallbackWindows.get(ip);
    if (lastAt !== undefined && now - lastAt < windowMs) {
      const remainingSec = Math.max(1, Math.ceil((windowMs - (now - lastAt)) / 1000));
      return { allowed: false, retryAfterSeconds: remainingSec };
    }
    fallbackWindows.set(ip, now);
    // Bound map memory in long-lived isolates
    if (fallbackWindows.size > 4096) {
      for (const [k, ts] of fallbackWindows.entries()) {
        if (now - ts >= windowMs) fallbackWindows.delete(k);
      }
    }
    return { allowed: true, retryAfterSeconds: 0 };
  }

  return {
    async fetch(request, env = {}) {
      const url = new URL(request.url);

      if (request.method === "OPTIONS") {
        return new Response(null, { status: 204, headers: CORS_HEADERS });
      }

      if (request.method === "GET" && (url.pathname === "/" || url.pathname === "/health")) {
        return jsonResponse(200, {
          ok: true,
          service: "micpro-eink-ai-proxy",
          rate_limit: "1 request per minute per IP",
          models: Array.from(ALLOWED_MODELS),
          styles: Object.keys(STYLE_DIRECTIVES),
        });
      }

      if (request.method !== "POST" || url.pathname !== "/v1/generate-eink") {
        return jsonResponse(404, {
          ok: false,
          code: "not_found",
          error: "Use POST /v1/generate-eink or GET /health",
        });
      }

      // 1. Validate request body BEFORE consuming IP rate-limit quota
      const rawText = await request.text();
      if (rawText.length > MAX_BODY_BYTES) {
        return jsonResponse(413, {
          ok: false,
          code: "payload_too_large",
          error: `Request body exceeds ${MAX_BODY_BYTES} bytes`,
        });
      }

      let payload;
      try {
        payload = JSON.parse(rawText);
      } catch {
        return jsonResponse(400, {
          ok: false,
          code: "invalid_json",
          error: "Request body must be valid JSON",
        });
      }

      const prompt = typeof payload?.prompt === "string" ? payload.prompt.trim() : "";
      if (!prompt) {
        return jsonResponse(400, {
          ok: false,
          code: "empty_prompt",
          error: "prompt is required",
        });
      }
      if (prompt.length > MAX_PROMPT_CHARS) {
        return jsonResponse(400, {
          ok: false,
          code: "prompt_too_long",
          error: `prompt must be <= ${MAX_PROMPT_CHARS} characters`,
        });
      }

      const style = typeof payload?.style === "string" && STYLE_DIRECTIVES[payload.style]
        ? payload.style
        : "bold_icon";

      const requestedModel = typeof payload?.model === "string"
        ? payload.model.trim()
        : (env.DEFAULT_MODEL || "gpt-image-2.6-flare");
      if (!ALLOWED_MODELS.has(requestedModel)) {
        return jsonResponse(400, {
          ok: false,
          code: "unsupported_model",
          error: `Unsupported model '${requestedModel}'`,
        });
      }

      const transparent = payload?.transparent !== false;

      // 2. Verify server configuration
      const apiKey = env.IMAGE_API_KEY;
      const baseURL = (env.UPSTREAM_BASE_URL || "https://cliproxyapi.endpoints.lol/v1").replace(/\/+$/, "");
      if (!apiKey) {
        return jsonResponse(500, {
          ok: false,
          code: "server_misconfigured",
          error: "IMAGE_API_KEY secret is not configured on Worker",
        });
      }

      // 3. Enforce strict 1 request / minute / IP rate limit
      const clientIP = getClientIP(request);
      const rl = await checkRateLimit(clientIP, env);
      if (!rl.allowed) {
        return jsonResponse(
          429,
          {
            ok: false,
            code: "rate_limited",
            retry_after_seconds: rl.retryAfterSeconds,
            error: `Rate limit exceeded (1 image per minute per IP). Retry in ${rl.retryAfterSeconds}s.`,
          },
          {
            "Retry-After": String(rl.retryAfterSeconds),
            "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0",
          }
        );
      }

      // 4. Call upstream /v1/images/generations cleanly (never /v1/responses, never output_format: gif)
      const upstreamPrompt = buildEInkPrompt(prompt, style);
      let upstreamRes;
      try {
        upstreamRes = await fetchFn(`${baseURL}/images/generations`, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${apiKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            model: requestedModel,
            prompt: upstreamPrompt,
            background: transparent ? "transparent" : "opaque",
          }),
          signal: AbortSignal.timeout(90_000),
        });
      } catch (err) {
        const isTimeout = err?.name === "TimeoutError" || err?.name === "AbortError";
        return jsonResponse(isTimeout ? 504 : 502, {
          ok: false,
          code: isTimeout ? "upstream_timeout" : "upstream_network_error",
          error: isTimeout
            ? "Upstream image generation timed out after 90s"
            : "Could not reach upstream image generator",
        });
      }

      const upstreamText = await upstreamRes.text();
      const lowerText = upstreamText.toLowerCase();

      if (!upstreamRes.ok) {
        if (upstreamRes.status === 429 || lowerText.includes("quota") || lowerText.includes("rate_limit")) {
          return jsonResponse(
            503,
            {
              ok: false,
              code: "upstream_quota_exceeded",
              error: "Upstream image generation quota is temporarily exhausted. Please try again later.",
            },
            { "Retry-After": "60" }
          );
        }
        if (upstreamRes.status === 401 || upstreamRes.status === 403 || lowerText.includes("auth_unavailable")) {
          return jsonResponse(
            503,
            {
              ok: false,
              code: "upstream_auth_unavailable",
              error: "Upstream image backend authentication is temporarily unavailable.",
            },
            { "Retry-After": "60" }
          );
        }
        if (upstreamRes.status === 400) {
          let detail = "Prompt was rejected by upstream image API.";
          try {
            const parsedErr = JSON.parse(upstreamText);
            detail = parsedErr?.error?.message || parsedErr?.detail || detail;
          } catch {}
          return jsonResponse(400, {
            ok: false,
            code: "prompt_rejected",
            error: String(detail).slice(0, 220),
          });
        }
        return jsonResponse(502, {
          ok: false,
          code: "upstream_error",
          error: `Upstream image API failed with HTTP ${upstreamRes.status}`,
        });
      }

      // 5. Parse & validate PNG b64_json payload
      let upstreamJSON;
      try {
        upstreamJSON = JSON.parse(upstreamText);
      } catch {
        return jsonResponse(502, {
          ok: false,
          code: "upstream_bad_gateway",
          error: "Upstream returned invalid JSON",
        });
      }

      const b64 = upstreamJSON?.data?.[0]?.b64_json;
      if (typeof b64 !== "string" || !b64.length) {
        return jsonResponse(502, {
          ok: false,
          code: "upstream_bad_gateway",
          error: "Upstream response did not contain data[0].b64_json",
        });
      }

      let pngBytes;
      try {
        pngBytes = decodeBase64Bytes(b64);
      } catch {
        return jsonResponse(502, {
          ok: false,
          code: "upstream_bad_gateway",
          error: "Upstream returned corrupt base64 image data",
        });
      }

      if (!isValidPNG(pngBytes)) {
        return jsonResponse(502, {
          ok: false,
          code: "upstream_bad_gateway",
          error: "Upstream image payload is not a valid PNG",
        });
      }

      const rateHeaders = {
        "X-RateLimit-Limit": "1",
        "X-RateLimit-Remaining": "0",
      };

      const accept = (request.headers.get("Accept") || "").toLowerCase();
      if (accept.includes("image/png") && !accept.includes("application/json")) {
        return new Response(pngBytes, {
          status: 200,
          headers: {
            "Content-Type": "image/png",
            "Cache-Control": "no-store",
            ...CORS_HEADERS,
            ...rateHeaders,
          },
        });
      }

      return jsonResponse(
        200,
        {
          ok: true,
          model: requestedModel,
          style,
          transparent,
          png_bytes: pngBytes.length,
          b64_json: b64,
        },
        rateHeaders
      );
    },
  };
}

export default createWorkerHandler();
