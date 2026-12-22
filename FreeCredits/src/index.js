// The Agora Pod free-credits service (Cloudflare Worker).
//
// Each new listener receives one OpenRouter API key with a spending cap, paid from
// The Agora's OpenRouter balance. When the cap is spent, OpenRouter refuses the key
// and the app asks the listener to connect their own AI account.
//
// The Agora's OpenRouter management key lives only in this Worker's secrets. It never
// reaches the app, the repository, or logs. Issued listener keys are never stored here:
// only their OpenRouter hash, so a key can be replaced or disabled later.

const OPENROUTER = "https://openrouter.ai/api/v1";
const INSTALL_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const DEVICECHECK_PRODUCTION = "api.devicecheck.apple.com";
const DEVICECHECK_DEVELOPMENT = "api.development.devicecheck.apple.com";
const MINIMUM_REISSUE_USD = 0.01;
const MAXIMUM_REISSUES = 5;

const MESSAGES = {
  unavailable: "Free AI credits are temporarily unavailable. Please try again in a few minutes, or connect your own AI.",
  badRequest: "This version of the app could not request free credits. Please update the app.",
  used: "You've used the free AI credits provided by The Agora LA. To keep using the app, please connect your own AI.",
  deviceUsed: "This device has already used the free AI credits provided by The Agora LA. To keep using the app, please connect your own AI.",
  deviceRequired: "Free AI credits from The Agora need a real iPhone or iPad. Connect your own AI to continue.",
  programDone: "The Agora's free AI credits have all been given out. Connect your own AI to keep going.",
  busyToday: "The Agora's free AI credits for today have all been given out. Try again tomorrow, or connect your own AI now.",
  retry: "Free credits were being set up at the same moment. Please try again.",
};

export default {
  async fetch(request, env) {
    try {
      return await route(request, env);
    } catch (error) {
      // Never log request bodies, keys, or provider responses.
      console.error("free-credits unexpected failure", error?.name ?? "Error");
      return reply(500, "unavailable", MESSAGES.unavailable);
    }
  },
};

export async function route(request, env, deps = {}) {
  const url = new URL(request.url);
  if (request.method === "GET" && url.pathname === "/health") {
    return json(200, { status: "ok" });
  }
  if (request.method === "POST" && url.pathname === "/v1/claim") {
    return claim(request, env, {
      fetch: deps.fetch ?? fetch.bind(globalThis),
      store: deps.store ?? d1Store(env.DB),
      now: deps.now ?? (() => new Date()),
    });
  }
  return json(404, { code: "not_found" });
}

async function claim(request, env, deps) {
  if (!env.OPENROUTER_MANAGEMENT_KEY) return reply(503, "unavailable", MESSAGES.unavailable);

  let body;
  try {
    body = await request.json();
  } catch {
    return reply(400, "bad_request", MESSAGES.badRequest);
  }
  const installID = typeof body?.installID === "string" ? body.installID.trim().toLowerCase() : "";
  if (!INSTALL_ID.test(installID)) return reply(400, "bad_request", MESSAGES.badRequest);

  const settings = readSettings(env);
  const installHash = await sha256Hex(`install:${installID}`);
  const existing = await deps.store.findClaim(installHash);
  if (existing) return reissue(existing, settings, env, deps);

  const now = deps.now();
  const dayStart = startOfUTCDay(now);
  const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
  const ipHash = await sha256Hex(`ip:${env.IP_HASH_SALT ?? ""}:${ip}`);
  if (await deps.store.countClaimsSince(dayStart) >= settings.maxPerDay) {
    return reply(429, "busy_today", MESSAGES.busyToday);
  }
  if (await deps.store.countClaimsFromNetworkSince(ipHash, dayStart) >= settings.maxPerNetworkPerDay) {
    return reply(429, "busy_today", MESSAGES.busyToday);
  }

  let device = null;
  if (hasDeviceCheck(env)) {
    const token = typeof body.deviceToken === "string" ? body.deviceToken.trim() : "";
    if (!token || token.length > 8192) return reply(403, "device_check_required", MESSAGES.deviceRequired);
    const host = body.deviceCheckEnvironment === "development" && env.ALLOW_DEVELOPMENT_DEVICES === "true"
      ? DEVICECHECK_DEVELOPMENT
      : DEVICECHECK_PRODUCTION;
    device = { token, host };
    const bits = await queryDeviceBits(env, device, deps.fetch);
    if (bits.invalid) return reply(403, "device_check_required", MESSAGES.deviceRequired);
    if (bits.bit0) return reply(409, "device_already_claimed", MESSAGES.deviceUsed);
  } else if (env.REQUIRE_DEVICE_CHECK === "true") {
    console.error("free-credits DeviceCheck is required but not configured");
    return reply(503, "unavailable", MESSAGES.unavailable);
  }

  const balance = await programBalance(env, deps.fetch);
  if (balance !== null && balance < settings.allowance) {
    return reply(410, "program_exhausted", MESSAGES.programDone);
  }

  const issued = await createKey(env, deps.fetch, settings.allowance, installHash);
  const inserted = await deps.store.insertClaim({
    installHash,
    keyHash: issued.hash,
    allowance: settings.allowance,
    ipHash,
    deviceVerified: device ? 1 : 0,
    createdAt: now.toISOString(),
  });
  if (!inserted) {
    await deleteKey(env, deps.fetch, issued.hash);
    return reply(409, "retry", MESSAGES.retry);
  }
  if (device) await markDeviceClaimed(env, device, deps.fetch);

  return json(201, {
    key: issued.key,
    allowanceUSD: settings.allowance,
    remainingUSD: settings.allowance,
  });
}

// A listener who disconnected or lost the saved key gets a replacement key with only
// the balance their old key had left, plus any raise in the allowance since it was
// issued. Each raise is paid once. The old key is then deleted.
async function reissue(existing, settings, env, deps) {
  const installHash = existing.install_hash;
  const oldKeyHash = existing.key_hash;
  const old = await getKey(env, deps.fetch, oldKeyHash);
  const usable = old && !old.disabled && typeof old.limit_remaining === "number";
  let remaining = usable ? Math.max(0, old.limit_remaining) : 0;
  let allowance = existing.allowance_usd;
  const raise = settings.allowance - allowance;
  if (usable && raise > 0 && existing.reissues < MAXIMUM_REISSUES) {
    const balance = await programBalance(env, deps.fetch);
    if (balance === null || balance >= raise) {
      remaining += raise;
      allowance = settings.allowance;
    }
  }
  if (remaining < MINIMUM_REISSUE_USD) return reply(402, "free_credits_used", MESSAGES.used);
  if (existing.reissues >= MAXIMUM_REISSUES) return reply(402, "free_credits_used", MESSAGES.used);

  const limit = Math.floor(remaining * 1_000_000) / 1_000_000;
  const issued = await createKey(env, deps.fetch, limit, installHash);
  const swapped = await deps.store.replaceKey(installHash, oldKeyHash, issued.hash, deps.now().toISOString(), allowance);
  if (!swapped) {
    await deleteKey(env, deps.fetch, issued.hash);
    return reply(409, "retry", MESSAGES.retry);
  }
  await deleteKey(env, deps.fetch, oldKeyHash);
  return json(200, {
    key: issued.key,
    allowanceUSD: allowance,
    remainingUSD: limit,
  });
}

function readSettings(env) {
  const number = (value, fallback, minimum) => {
    const parsed = Number.parseFloat(value);
    return Number.isFinite(parsed) && parsed >= minimum ? parsed : fallback;
  };
  return {
    allowance: number(env.FREE_ALLOWANCE_USD, 2, 0.01),
    // Zero pauses new listeners; existing listeners keep their keys.
    maxPerDay: Math.floor(number(env.MAX_NEW_LISTENERS_PER_DAY, 50, 0)),
    maxPerNetworkPerDay: Math.floor(number(env.MAX_NEW_LISTENERS_PER_NETWORK_PER_DAY, 25, 0)),
  };
}

// MARK: OpenRouter management API

async function openRouter(env, fetchImpl, method, path, payload) {
  const response = await fetchImpl(`${OPENROUTER}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${env.OPENROUTER_MANAGEMENT_KEY}`,
      "Content-Type": "application/json",
    },
    body: payload === undefined ? undefined : JSON.stringify(payload),
  });
  const text = await response.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = null;
  }
  return { status: response.status, data };
}

async function createKey(env, fetchImpl, limit, installHash) {
  const { status, data } = await openRouter(env, fetchImpl, "POST", "/keys", {
    name: `Agora Pod free listener ${installHash.slice(0, 12)}`,
    limit,
    include_byok_in_limit: false,
  });
  if (status < 200 || status > 299 || typeof data?.key !== "string" || typeof data?.data?.hash !== "string") {
    console.error("free-credits key creation failed", status);
    throw new Error("KeyCreationFailed");
  }
  return { key: data.key, hash: data.data.hash };
}

async function getKey(env, fetchImpl, hash) {
  const { status, data } = await openRouter(env, fetchImpl, "GET", `/keys/${encodeURIComponent(hash)}`);
  if (status === 404) return null;
  if (status < 200 || status > 299 || !data?.data) {
    console.error("free-credits key lookup failed", status);
    throw new Error("KeyLookupFailed");
  }
  return data.data;
}

async function deleteKey(env, fetchImpl, hash) {
  const { status } = await openRouter(env, fetchImpl, "DELETE", `/keys/${encodeURIComponent(hash)}`);
  if (status !== 404 && (status < 200 || status > 299)) {
    console.error("free-credits key deletion failed", status);
  }
}

// Returns the Agora account's remaining balance, or null when it cannot be read.
// The balance itself is the hard spending cap, so an unreadable balance is not fatal.
async function programBalance(env, fetchImpl) {
  const { status, data } = await openRouter(env, fetchImpl, "GET", "/credits");
  const total = data?.data?.total_credits;
  const used = data?.data?.total_usage;
  if (status !== 200 || typeof total !== "number" || typeof used !== "number") {
    console.error("free-credits balance unavailable", status);
    return null;
  }
  return total - used;
}

// MARK: Apple DeviceCheck

function hasDeviceCheck(env) {
  return Boolean(env.DEVICECHECK_KEY_ID && env.DEVICECHECK_PRIVATE_KEY && env.APPLE_TEAM_ID);
}

async function queryDeviceBits(env, device, fetchImpl) {
  const response = await deviceCheck(env, device, fetchImpl, "query_two_bits", {});
  const text = await response.text();
  if (response.status === 400) return { invalid: true, bit0: false };
  if (response.status !== 200) {
    console.error("free-credits DeviceCheck query failed", response.status);
    throw new Error("DeviceCheckFailed");
  }
  if (!text.trim().startsWith("{")) return { invalid: false, bit0: false }; // "Failed to find bit state"
  const bits = JSON.parse(text);
  return { invalid: false, bit0: bits.bit0 === true };
}

async function markDeviceClaimed(env, device, fetchImpl) {
  const response = await deviceCheck(env, device, fetchImpl, "update_two_bits", { bit0: true, bit1: false });
  if (response.status !== 200) console.error("free-credits DeviceCheck update failed", response.status);
}

async function deviceCheck(env, device, fetchImpl, action, extra) {
  return fetchImpl(`https://${device.host}/v1/${action}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${await appleJWT(env)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      device_token: device.token,
      transaction_id: crypto.randomUUID(),
      timestamp: Date.now(),
      ...extra,
    }),
  });
}

export async function appleJWT(env, nowSeconds = Math.floor(Date.now() / 1000)) {
  const header = base64url(utf8(JSON.stringify({ alg: "ES256", kid: env.DEVICECHECK_KEY_ID })));
  const claims = base64url(utf8(JSON.stringify({ iss: env.APPLE_TEAM_ID, iat: nowSeconds })));
  const signingInput = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDER(env.DEVICECHECK_PRIVATE_KEY),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8(signingInput));
  return `${signingInput}.${base64url(new Uint8Array(signature))}`;
}

// MARK: Storage

export function d1Store(db) {
  return {
    async findClaim(installHash) {
      return db.prepare("SELECT install_hash, key_hash, allowance_usd, reissues FROM claims WHERE install_hash = ?")
        .bind(installHash).first();
    },
    async countClaimsSince(since) {
      const row = await db.prepare("SELECT COUNT(*) AS n FROM claims WHERE created_at >= ?").bind(since).first();
      return row?.n ?? 0;
    },
    async countClaimsFromNetworkSince(ipHash, since) {
      const row = await db.prepare("SELECT COUNT(*) AS n FROM claims WHERE ip_hash = ? AND created_at >= ?")
        .bind(ipHash, since).first();
      return row?.n ?? 0;
    },
    async insertClaim(claim) {
      const result = await db.prepare(
        `INSERT INTO claims (install_hash, key_hash, allowance_usd, ip_hash, device_verified, created_at, reissues)
         VALUES (?, ?, ?, ?, ?, ?, 0) ON CONFLICT(install_hash) DO NOTHING`,
      ).bind(claim.installHash, claim.keyHash, claim.allowance, claim.ipHash, claim.deviceVerified, claim.createdAt).run();
      return (result.meta?.changes ?? 0) > 0;
    },
    async replaceKey(installHash, oldKeyHash, newKeyHash, at, allowance) {
      const result = await db.prepare(
        `UPDATE claims SET key_hash = ?, reissues = reissues + 1, reissued_at = ?, allowance_usd = ?
         WHERE install_hash = ? AND key_hash = ?`,
      ).bind(newKeyHash, at, allowance, installHash, oldKeyHash).run();
      return (result.meta?.changes ?? 0) > 0;
    },
  };
}

// MARK: Helpers

function reply(status, code, message) {
  return json(status, { code, message });
}

function json(status, value) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function startOfUTCDay(date) {
  return `${date.toISOString().slice(0, 10)}T00:00:00.000Z`;
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest("SHA-256", utf8(text));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function utf8(text) {
  return new TextEncoder().encode(text);
}

function base64url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToDER(pem) {
  const body = pem.replace(/-----(BEGIN|END) [A-Z ]+-----/g, "").replace(/\\n/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(body), (character) => character.charCodeAt(0));
}
