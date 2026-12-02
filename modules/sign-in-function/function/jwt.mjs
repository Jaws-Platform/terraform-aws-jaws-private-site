/**
 * Verifying Cognito ID tokens: RS256 JWTs signed by a key in the user pool's
 * JWKS. Nothing here logs, and no error leaves `inspectIdToken`: a token that
 * fails any check, for any reason, is `null`.
 */
import { createPublicKey, verify } from "node:crypto";

const SEGMENT = /^[A-Za-z0-9_-]+$/;

/**
 * How long any request to Cognito may take, in milliseconds. A viewer-request
 * function has 5 seconds, and the callback makes two requests in a row.
 */
export const FETCH_TIMEOUT_MS = 2000;

/** The least time between two JWKS fetches, in seconds, once the first has run. */
const REFETCH_SECONDS = 60;

/**
 * The pool's signing keys, fetched on first use and kept for the life of the
 * instance. A kid that isn't cached refetches the JWKS, but at most once a
 * minute: anyone can make up a kid, and each fetch costs the request time and
 * the region's Lambda concurrency. Within the minute an unknown kid is simply
 * unknown. A failed fetch throws, keeps the keys it had, and starts the
 * minute too. Until a first fetch succeeds, every call tries again, since
 * nothing can be checked without the keys.
 *
 * @param {{ url: string, fetch: typeof globalThis.fetch, now: () => number }} options
 *   `now` returns epoch seconds.
 * @returns {(kid: string) => Promise<import("node:crypto").KeyObject | null>}
 */
export function createKeyStore({ url, fetch, now }) {
  /** @type {Map<string, import("node:crypto").KeyObject> | null} */
  let keys = null;
  let lastLoad = -Infinity;

  async function load() {
    lastLoad = now();
    const response = await fetch(url, { signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
    if (!response.ok) throw new Error(`the JWKS request answered ${response.status}`);
    const body = await response.json();
    const loaded = new Map();
    for (const jwk of Array.isArray(body?.keys) ? body.keys : []) {
      if (jwk?.kty !== "RSA" || typeof jwk.kid !== "string") continue;
      if (jwk.use !== undefined && jwk.use !== "sig") continue;
      if (jwk.alg !== undefined && jwk.alg !== "RS256") continue;
      if (typeof jwk.n !== "string" || typeof jwk.e !== "string" || jwk.n === "" || jwk.e === "") continue;
      try {
        loaded.set(jwk.kid, createPublicKey({ key: { kty: "RSA", n: jwk.n, e: jwk.e }, format: "jwk" }));
      } catch {
        // A key Node can't read signs nothing we accept.
      }
    }
    keys = loaded;
  }

  return async function getKey(kid) {
    if (keys === null) await load();
    if (keys.has(kid)) return keys.get(kid);
    if (now() - lastLoad < REFETCH_SECONDS) return null;
    await load();
    return keys.get(kid) ?? null;
  };
}

/** A base64url JSON object, or null. */
function decodeObject(segment) {
  const value = JSON.parse(Buffer.from(segment, "base64url").toString("utf8"));
  return value !== null && typeof value === "object" && !Array.isArray(value) ? value : null;
}

/**
 * Checks a token in full, and says which of three things it is. A token
 * whose signature, issuer, audience and use all hold is:
 *
 * - `valid`: unexpired, and in the group;
 * - `expired`: in the group, but `now() >= exp`, so it may be refreshed;
 * - `not-in-group`: unexpired, but without the group in `cognito:groups`.
 *
 * Anything else is `null`, an expired token outside the group included. Only a
 * genuine token can be any of the three; callers check for the one they want.
 *
 * @param {unknown} token
 * @param {{ issuer: string, clientId: string, group: string, now: () => number,
 *   getKey: (kid: string) => Promise<import("node:crypto").KeyObject | null> }} options
 * @returns {Promise<{ claims: Record<string, unknown>, status: "valid" | "expired" | "not-in-group" } | null>}
 */
export async function inspectIdToken(token, { issuer, clientId, group, now, getKey }) {
  try {
    if (typeof token !== "string") return null;
    const parts = token.split(".");
    if (parts.length !== 3 || !parts.every((part) => SEGMENT.test(part))) return null;
    const [encodedHeader, encodedClaims, encodedSignature] = parts;

    const header = decodeObject(encodedHeader);
    if (header === null || header.alg !== "RS256" || typeof header.kid !== "string") return null;
    // No extension is understood, so none may be critical (RFC 7515, 4.1.11).
    if (header.crit !== undefined) return null;

    const claims = decodeObject(encodedClaims);
    if (claims === null) return null;
    if (claims.iss !== issuer || claims.aud !== clientId || claims.token_use !== "id") return null;
    if (typeof claims.exp !== "number" || !Number.isFinite(claims.exp)) return null;
    const groups = claims["cognito:groups"];
    const inGroup = Array.isArray(groups) && groups.includes(group);
    const expired = now() >= claims.exp;
    if (!inGroup && expired) return null;

    const key = await getKey(header.kid);
    if (!key || key.asymmetricKeyType !== "rsa") return null;
    const signed = Buffer.from(`${encodedHeader}.${encodedClaims}`, "ascii");
    if (!verify("RSA-SHA256", signed, key, Buffer.from(encodedSignature, "base64url"))) return null;

    if (!inGroup) return { claims, status: "not-in-group" };
    return { claims, status: expired ? "expired" : "valid" };
  } catch {
    return null;
  }
}

/**
 * A valid ID token's claims, or null. Valid means RS256 with a kid in the
 * pool's JWKS and a good signature; `iss` is the pool; `aud` is the client;
 * `token_use` is `id`; `now() < exp`; and `cognito:groups` holds the group.
 *
 * @param {unknown} token
 * @param {Parameters<typeof inspectIdToken>[1]} options
 * @returns {Promise<Record<string, unknown> | null>}
 */
export async function verifyIdToken(token, options) {
  const result = await inspectIdToken(token, options);
  return result?.status === "valid" ? result.claims : null;
}
