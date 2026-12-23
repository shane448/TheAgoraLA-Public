import assert from "node:assert/strict";
import { test } from "node:test";
import { appleJWT, route } from "../src/index.js";

const INSTALL = "3f2b8c1e-9a4d-4e6f-8b2a-1c3d5e7f9a0b";

function memoryStore() {
  const rows = new Map();
  return {
    rows,
    async findClaim(hash) { return rows.get(hash) ?? null; },
    async countClaimsSince(since) { return [...rows.values()].filter((row) => row.created_at >= since).length; },
    async countClaimsFromNetworkSince(ipHash, since) {
      return [...rows.values()].filter((row) => row.ip_hash === ipHash && row.created_at >= since).length;
    },
    async insertClaim(claim) {
      if (rows.has(claim.installHash)) return false;
      rows.set(claim.installHash, {
        install_hash: claim.installHash,
        key_hash: claim.keyHash,
        allowance_usd: claim.allowance,
        ip_hash: claim.ipHash,
        created_at: claim.createdAt,
        reissues: 0,
      });
      return true;
    },
    async replaceKey(installHash, oldHash, newHash, at, allowance) {
      const row = rows.get(installHash);
      if (!row || row.key_hash !== oldHash) return false;
      row.key_hash = newHash;
      row.allowance_usd = allowance;
      row.reissues += 1;
      return true;
    },
  };
}

function fakeOpenRouter({ balance = 50, apple = {} } = {}) {
  const keys = new Map();
  const calls = [];
  let counter = 0;
  const deviceBits = new Map();
  const respond = (status, value) => new Response(typeof value === "string" ? value : JSON.stringify(value), { status });
  const fetchImpl = async (url, init = {}) => {
    const { pathname, host } = new URL(url);
    const body = init.body ? JSON.parse(init.body) : undefined;
    calls.push({ host, pathname, method: init.method ?? "GET", body, auth: init.headers?.Authorization });
    if (host.endsWith("devicecheck.apple.com")) {
      if (apple.invalid) return respond(400, "Missing or incorrectly formatted device token payload");
      if (pathname === "/v1/query_two_bits") {
        return deviceBits.has(body.device_token)
          ? respond(200, { bit0: deviceBits.get(body.device_token), bit1: false })
          : respond(200, "Failed to find bit state");
      }
      deviceBits.set(body.device_token, body.bit0);
      return respond(200, "");
    }
    if (pathname === "/api/v1/credits") return respond(200, { data: { total_credits: balance, total_usage: 0 } });
    if (pathname === "/api/v1/keys" && init.method === "POST") {
      counter += 1;
      const hash = `hash-${counter}`;
      keys.set(hash, { hash, limit: body.limit, limit_remaining: body.limit, disabled: false });
      return respond(201, { key: `sk-or-v1-listener-${counter}`, data: keys.get(hash) });
    }
    const hash = decodeURIComponent(pathname.replace("/api/v1/keys/", ""));
    if (init.method === "DELETE") {
      keys.delete(hash);
      return respond(200, { deleted: true });
    }
    return keys.has(hash) ? respond(200, { data: keys.get(hash) }) : respond(404, { error: { message: "Not found" } });
  };
  return { fetchImpl, keys, calls };
}

function claimRequest(body, ip = "203.0.113.7") {
  return new Request("https://free.example/v1/claim", {
    method: "POST",
    headers: { "Content-Type": "application/json", "CF-Connecting-IP": ip },
    body: JSON.stringify(body),
  });
}

const baseEnv = {
  OPENROUTER_MANAGEMENT_KEY: "management-secret",
  FREE_ALLOWANCE_USD: "1.00",
  MAX_NEW_LISTENERS_PER_DAY: "50",
  MAX_NEW_LISTENERS_PER_NETWORK_PER_DAY: "25",
  REQUIRE_DEVICE_CHECK: "false",
  IP_HASH_SALT: "salt",
};

test("a new listener receives one capped key and the management key never leaves the server", async () => {
  const store = memoryStore();
  const openRouter = fakeOpenRouter();
  const response = await route(claimRequest({ installID: INSTALL }), baseEnv, { store, fetch: openRouter.fetchImpl });
  assert.equal(response.status, 201);
  const body = await response.json();
  assert.equal(body.key, "sk-or-v1-listener-1");
  assert.equal(body.allowanceUSD, 1);
  assert.equal(body.remainingUSD, 1);
  assert.ok(!JSON.stringify(body).includes("management-secret"));
  const created = openRouter.calls.find((call) => call.method === "POST" && call.pathname === "/api/v1/keys");
  assert.equal(created.body.limit, 1);
  assert.equal(created.auth, "Bearer management-secret");
  const [row] = store.rows.values();
  assert.equal(row.key_hash, "hash-1");
  assert.ok(!JSON.stringify(row).includes(INSTALL), "install IDs are stored only as hashes");
  assert.ok(!JSON.stringify(row).includes("203.0.113.7"), "network addresses are stored only as hashes");
});

test("the same install gets a replacement key carrying only its remaining balance", async () => {
  const store = memoryStore();
  const openRouter = fakeOpenRouter();
  await route(claimRequest({ installID: INSTALL }), baseEnv, { store, fetch: openRouter.fetchImpl });
  openRouter.keys.get("hash-1").limit_remaining = 0.4;

  const response = await route(claimRequest({ installID: INSTALL.toUpperCase() }), baseEnv, { store, fetch: openRouter.fetchImpl });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.key, "sk-or-v1-listener-2");
  assert.equal(body.remainingUSD, 0.4);
  assert.equal(openRouter.keys.get("hash-2").limit, 0.4);
  assert.ok(!openRouter.keys.has("hash-1"), "the old key is deleted");
  assert.equal(store.rows.size, 1);
});

test("a spent allowance is not refilled", async () => {
  const store = memoryStore();
  const openRouter = fakeOpenRouter();
  await route(claimRequest({ installID: INSTALL }), baseEnv, { store, fetch: openRouter.fetchImpl });
  openRouter.keys.get("hash-1").limit_remaining = 0;
  const response = await route(claimRequest({ installID: INSTALL }), baseEnv, { store, fetch: openRouter.fetchImpl });
  assert.equal(response.status, 402);
  assert.equal((await response.json()).code, "free_credits_used");
  assert.equal(openRouter.keys.size, 1, "no new key is created");
});

test("raising the allowance tops up an existing listener once", async () => {
  const store = memoryStore();
  const openRouter = fakeOpenRouter();
  const deps = { store, fetch: openRouter.fetchImpl };
  await route(claimRequest({ installID: INSTALL }), baseEnv, deps);
  openRouter.keys.get("hash-1").limit_remaining = 0;

  const raised = { ...baseEnv, FREE_ALLOWANCE_USD: "5.00" };
  const first = await route(claimRequest({ installID: INSTALL }), raised, deps);
  assert.equal(first.status, 200);
  const body = await first.json();
  assert.equal(body.remainingUSD, 4, "only the raise is added");
  assert.equal(body.allowanceUSD, 5);
  assert.equal(openRouter.keys.get("hash-2").limit, 4);

  openRouter.keys.get("hash-2").limit_remaining = 0;
  const second = await route(claimRequest({ installID: INSTALL }), raised, deps);
  assert.equal(second.status, 402, "the same raise is never paid twice");
});

test("a disabled key or a low Agora balance gets no raise", async () => {
  const raised = { ...baseEnv, FREE_ALLOWANCE_USD: "5.00" };
  const disabled = fakeOpenRouter();
  const disabledDeps = { store: memoryStore(), fetch: disabled.fetchImpl };
  await route(claimRequest({ installID: INSTALL }), baseEnv, disabledDeps);
  disabled.keys.get("hash-1").disabled = true;
  assert.equal((await route(claimRequest({ installID: INSTALL }), raised, disabledDeps)).status, 402);

  const low = fakeOpenRouter({ balance: 3 });
  const lowDeps = { store: memoryStore(), fetch: low.fetchImpl };
  await route(claimRequest({ installID: INSTALL }), baseEnv, lowDeps);
  low.keys.get("hash-1").limit_remaining = 0.5;
  const kept = await route(claimRequest({ installID: INSTALL }), raised, lowDeps);
  assert.equal((await kept.json()).remainingUSD, 0.5, "what they had left is still theirs");
});

test("new listeners stop when the Agora balance cannot cover another allowance", async () => {
  const openRouter = fakeOpenRouter({ balance: 0.75 });
  const response = await route(claimRequest({ installID: INSTALL }), baseEnv, { store: memoryStore(), fetch: openRouter.fetchImpl });
  assert.equal(response.status, 410);
  assert.equal((await response.json()).code, "program_exhausted");
  assert.equal(openRouter.keys.size, 0);
});

test("daily and per-network limits hold", async () => {
  const store = memoryStore();
  const openRouter = fakeOpenRouter();
  const env = { ...baseEnv, MAX_NEW_LISTENERS_PER_NETWORK_PER_DAY: "2" };
  const ids = ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222", "33333333-3333-4333-8333-333333333333"];
  const statuses = [];
  for (const installID of ids) {
    statuses.push((await route(claimRequest({ installID }), env, { store, fetch: openRouter.fetchImpl })).status);
  }
  assert.deepEqual(statuses, [201, 201, 429]);
  const otherNetwork = await route(claimRequest({ installID: ids[2] }, "198.51.100.9"), env, { store, fetch: openRouter.fetchImpl });
  assert.equal(otherNetwork.status, 201);
});

test("a daily limit of zero pauses new listeners", async () => {
  const openRouter = fakeOpenRouter();
  const response = await route(
    claimRequest({ installID: INSTALL }),
    { ...baseEnv, MAX_NEW_LISTENERS_PER_DAY: "0" },
    { store: memoryStore(), fetch: openRouter.fetchImpl },
  );
  assert.equal(response.status, 429);
  assert.equal(openRouter.keys.size, 0);
});

test("malformed requests and missing configuration are refused", async () => {
  const deps = { store: memoryStore(), fetch: fakeOpenRouter().fetchImpl };
  assert.equal((await route(claimRequest({ installID: "not-an-id" }), baseEnv, deps)).status, 400);
  assert.equal((await route(claimRequest({ installID: INSTALL }), { ...baseEnv, OPENROUTER_MANAGEMENT_KEY: "" }, deps)).status, 503);
  assert.equal((await route(claimRequest({ installID: INSTALL }), { ...baseEnv, REQUIRE_DEVICE_CHECK: "true" }, deps)).status, 503);
  assert.equal((await route(new Request("https://free.example/health"), baseEnv, deps)).status, 200);
});

test("DeviceCheck allows one free allowance per device", async () => {
  const keyPair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keyPair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----`;
  const env = { ...baseEnv, REQUIRE_DEVICE_CHECK: "true", DEVICECHECK_KEY_ID: "ABC123DEFG", DEVICECHECK_PRIVATE_KEY: pem, APPLE_TEAM_ID: "46YPJ6ZY6P" };
  const store = memoryStore();
  const openRouter = fakeOpenRouter();

  const missing = await route(claimRequest({ installID: INSTALL }), env, { store, fetch: openRouter.fetchImpl });
  assert.equal(missing.status, 403);

  const first = await route(claimRequest({ installID: INSTALL, deviceToken: "device-A" }), env, { store, fetch: openRouter.fetchImpl });
  assert.equal(first.status, 201);
  const appleCall = openRouter.calls.find((call) => call.host === "api.devicecheck.apple.com");
  assert.ok(appleCall, "production DeviceCheck is used by default");

  const reinstall = await route(
    claimRequest({ installID: "44444444-4444-4444-8444-444444444444", deviceToken: "device-A" }),
    env,
    { store, fetch: openRouter.fetchImpl },
  );
  assert.equal(reinstall.status, 409);
  assert.equal((await reinstall.json()).code, "device_already_claimed");

  const invalid = await route(
    claimRequest({ installID: "55555555-5555-4555-8555-555555555555", deviceToken: "forged" }),
    env,
    { store, fetch: fakeOpenRouter({ apple: { invalid: true } }).fetchImpl },
  );
  assert.equal(invalid.status, 403);

  const token = await appleJWT(env, 1_800_000_000);
  const [header, claims, signature] = token.split(".");
  const decode = (part) => JSON.parse(Buffer.from(part, "base64url").toString());
  assert.deepEqual(decode(header), { alg: "ES256", kid: "ABC123DEFG" });
  assert.deepEqual(decode(claims), { iss: "46YPJ6ZY6P", iat: 1_800_000_000 });
  const verified = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    keyPair.publicKey,
    Buffer.from(signature, "base64url"),
    new TextEncoder().encode(`${header}.${claims}`),
  );
  assert.ok(verified, "the Apple token is a valid ES256 signature");
});
