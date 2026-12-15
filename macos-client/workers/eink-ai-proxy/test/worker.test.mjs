import assert from "node:assert/strict";
import test from "node:test";
import { createWorkerHandler, buildEInkPrompt, IpRateLimiter } from "../src/index.mjs";

// Minimal valid 1x1 transparent PNG
const VALID_PNG_B64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";

const BASE_ENV = {
  IMAGE_API_KEY: "test-secret-never-real",
  UPSTREAM_BASE_URL: "https://cliproxyapi.endpoints.lol/v1",
  RATE_LIMIT_WINDOW_SECONDS: "60",
};

function makeRequest(body, { ip = "203.0.113.10", accept = "application/json", method = "POST", path = "/v1/generate-eink" } = {}) {
  return new Request(`https://worker.example${path}`, {
    method,
    headers: {
      "Content-Type": "application/json",
      Accept: accept,
      "CF-Connecting-IP": ip,
    },
    body: body === undefined ? undefined : (typeof body === "string" ? body : JSON.stringify(body)),
  });
}

test("GET /health reports service metadata and rate limit policy", async () => {
  const worker = createWorkerHandler();
  const res = await worker.fetch(makeRequest(undefined, { method: "GET", path: "/health" }), BASE_ENV);
  assert.equal(res.status, 200);
  const data = await res.json();
  assert.equal(data.ok, true);
  assert.equal(data.service, "micpro-eink-ai-proxy");
  assert.ok(data.models.includes("gpt-image-2.6-flare"));
});

test("POST /v1/generate-eink happy path calls /images/generations and validates PNG", async () => {
  let capturedURL = "";
  let capturedHeaders = null;
  let capturedBody = null;

  const mockFetch = async (url, init) => {
    capturedURL = url;
    capturedHeaders = init.headers;
    capturedBody = JSON.parse(init.body);
    return new Response(JSON.stringify({ data: [{ b64_json: VALID_PNG_B64 }] }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  };

  const worker = createWorkerHandler({ fetchFn: mockFetch, nowFn: () => 1_000_000 });
  const res = await worker.fetch(
    makeRequest({ prompt: "cyberpunk cat with headphones", style: "bold_icon", model: "gpt-image-2.6-flare", transparent: true }),
    BASE_ENV
  );

  assert.equal(res.status, 200);
  assert.equal(capturedURL, "https://cliproxyapi.endpoints.lol/v1/images/generations");
  assert.equal(capturedHeaders.Authorization, "Bearer test-secret-never-real");
  assert.equal(capturedBody.model, "gpt-image-2.6-flare");
  assert.equal(capturedBody.background, "transparent");
  assert.ok(capturedBody.prompt.includes("6-color Spectra E-Ink palette"));
  assert.equal(res.headers.get("X-RateLimit-Limit"), "1");
  assert.equal(res.headers.get("X-RateLimit-Remaining"), "0");

  const json = await res.json();
  assert.equal(json.ok, true);
  assert.equal(json.b64_json, VALID_PNG_B64);
  assert.ok(json.png_bytes > 32);
});

test("Strict 1 req/min/IP rate limiting blocks 2nd request within 60s, allows other IPs, and resets after 60s", async () => {
  let now = 5_000_000;
  let upstreamCalls = 0;
  const mockFetch = async () => {
    upstreamCalls += 1;
    return new Response(JSON.stringify({ data: [{ b64_json: VALID_PNG_B64 }] }), { status: 200 });
  };
  const worker = createWorkerHandler({ fetchFn: mockFetch, nowFn: () => now });

  // 1st request from IP A -> 200 OK
  const r1 = await worker.fetch(makeRequest({ prompt: "rocket" }, { ip: "198.51.100.1" }), BASE_ENV);
  assert.equal(r1.status, 200);

  // 2nd request from IP A 15s later -> 429 Rate Limited
  now += 15_000;
  const r2 = await worker.fetch(makeRequest({ prompt: "rocket 2" }, { ip: "198.51.100.1" }), BASE_ENV);
  assert.equal(r2.status, 429);
  assert.equal(r2.headers.get("Retry-After"), "45");
  const err2 = await r2.json();
  assert.equal(err2.code, "rate_limited");
  assert.equal(err2.retry_after_seconds, 45);
  assert.equal(upstreamCalls, 1); // Upstream was NOT hit!

  // Request from IP B -> 200 OK
  const rB = await worker.fetch(makeRequest({ prompt: "cat" }, { ip: "198.51.100.2" }), BASE_ENV);
  assert.equal(rB.status, 200);
  assert.equal(upstreamCalls, 2);

  // Advance past 60s window -> IP A succeeds again
  now += 46_000;
  const r3 = await worker.fetch(makeRequest({ prompt: "rocket 3" }, { ip: "198.51.100.1" }), BASE_ENV);
  assert.equal(r3.status, 200);
  assert.equal(upstreamCalls, 3);
});

test("Validation errors return 400 BEFORE consuming IP rate-limit budget", async () => {
  let upstreamCalls = 0;
  const mockFetch = async () => {
    upstreamCalls += 1;
    return new Response(JSON.stringify({ data: [{ b64_json: VALID_PNG_B64 }] }), { status: 200 });
  };
  const worker = createWorkerHandler({ fetchFn: mockFetch, nowFn: () => 2_000_000 });

  const bad1 = await worker.fetch(makeRequest({ prompt: "   " }, { ip: "198.51.100.9" }), BASE_ENV);
  assert.equal(bad1.status, 400);
  const bad2 = await worker.fetch(makeRequest({ prompt: "ok", model: "gpt-6-invalid" }, { ip: "198.51.100.9" }), BASE_ENV);
  assert.equal(bad2.status, 400);
  assert.equal(upstreamCalls, 0);

  // Valid request right after still succeeds because bad requests didn't consume budget
  const good = await worker.fetch(makeRequest({ prompt: "lightning bolt" }, { ip: "198.51.100.9" }), BASE_ENV);
  assert.equal(good.status, 200);
});

test("Upstream quota / auth_unavailable / timeout / bad PNG map to clean error codes", async () => {
  // 1. auth_unavailable
  let worker = createWorkerHandler({
    fetchFn: async () => new Response('{"error":"auth_unavailable"}', { status: 503 }),
  });
  let res = await worker.fetch(makeRequest({ prompt: "badge" }, { ip: "10.0.0.1" }), BASE_ENV);
  assert.equal(res.status, 503);
  assert.equal((await res.json()).code, "upstream_auth_unavailable");

  // 2. Upstream 429 quota exhausted
  worker = createWorkerHandler({
    fetchFn: async () => new Response('{"error":{"message":"quota exceeded"}}', { status: 429 }),
  });
  res = await worker.fetch(makeRequest({ prompt: "badge" }, { ip: "10.0.0.2" }), BASE_ENV);
  assert.equal(res.status, 503);
  assert.equal((await res.json()).code, "upstream_quota_exceeded");

  // 3. Upstream timeout
  worker = createWorkerHandler({
    fetchFn: async () => {
      const err = new Error("timed out");
      err.name = "TimeoutError";
      throw err;
    },
  });
  res = await worker.fetch(makeRequest({ prompt: "badge" }, { ip: "10.0.0.3" }), BASE_ENV);
  assert.equal(res.status, 504);
  assert.equal((await res.json()).code, "upstream_timeout");

  // 4. Upstream non-PNG payload
  worker = createWorkerHandler({
    fetchFn: async () => new Response(JSON.stringify({ data: [{ b64_json: btoa("not-a-png-file-at-all-1234567890") }] }), { status: 200 }),
  });
  res = await worker.fetch(makeRequest({ prompt: "badge" }, { ip: "10.0.0.4" }), BASE_ENV);
  assert.equal(res.status, 502);
  assert.equal((await res.json()).code, "upstream_bad_gateway");

  // 5. Missing secret -> 500
  worker = createWorkerHandler();
  res = await worker.fetch(makeRequest({ prompt: "badge" }, { ip: "10.0.0.5" }), {});
  assert.equal(res.status, 500);
  assert.equal((await res.json()).code, "server_misconfigured");
});

test("buildEInkPrompt wraps user subject cleanly for all styles", () => {
  const out = buildEInkPrompt("owl emblem", "pixel_art");
  assert.ok(out.includes("pixel art"));
  assert.ok(out.includes("owl emblem"));
  assert.ok(out.includes("240x208"));
});

test("IpRateLimiter Durable Object enforces atomic 1 req/min/IP across distinct worker isolates", async () => {
  const backingStores = new Map();
  function makeDOBinding() {
    return {
      idFromName(name) { return name; },
      get(id) {
        if (!backingStores.has(id)) {
          const kv = new Map();
          backingStores.set(id, new IpRateLimiter({ storage: { get: async (k) => kv.get(k), put: async (k, v) => kv.set(k, v) } }, BASE_ENV));
        }
        return backingStores.get(id);
      },
    };
  }
  const envWithDO = { ...BASE_ENV, RATE_LIMITER_DO: makeDOBinding() };
  let upstreamCalls = 0;
  const mockFetch = async () => {
    upstreamCalls += 1;
    return new Response(JSON.stringify({ data: [{ b64_json: VALID_PNG_B64 }] }), { status: 200 });
  };

  // Two completely separate worker isolates sharing the same DO binding!
  const isolateA = createWorkerHandler({ fetchFn: mockFetch });
  const isolateB = createWorkerHandler({ fetchFn: mockFetch });

  const r1 = await isolateA.fetch(makeRequest({ prompt: "jumping cat" }, { ip: "198.51.100.77" }), envWithDO);
  assert.equal(r1.status, 200);
  const r2 = await isolateB.fetch(makeRequest({ prompt: "second cat" }, { ip: "198.51.100.77" }), envWithDO);
  assert.equal(r2.status, 429);
  assert.equal(upstreamCalls, 1);
  const body2 = await r2.json();
  assert.equal(body2.code, "rate_limited");
  assert.ok(body2.retry_after_seconds >= 1 && body2.retry_after_seconds <= 60);
});
