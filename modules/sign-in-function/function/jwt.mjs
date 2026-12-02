/**
 * Verifying Cognito ID tokens: RS256 JWTs signed by a key in the user pool's
 * JWKS. Nothing here logs, and no error leaves `inspectIdToken`: a token that
 * fails any check, for any reason, is `null`.
 */
import { createPublicKey, verify } from "node:crypto";

const SEGMENT = /^[A-Za-z0-9_-]+$/;

/**
 * The pool's signing keys, fetched on first use and kept for the life of the
 * instance. A kid that isn't cached refetches the JWKS once; a failed fetch
 * throws and keeps the keys it had.
 *
 * @param {{ url: string, fetch: typeof globalThis.fetch }} options
 * @returns {(kid: string) => Promise<import("node:crypto").KeyObject | null>}
 */
export function createKeyStore({ url, fetch }) {
  /** @type {Map<string, import("node:crypto").KeyObject> | null} */
  let keys = null;

  async function load() {
    const response = await fetch(url);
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
 * Checks a token in full, except that an expired one is reported rather than
 * refused: `{ claims, expired }` for a token whose signature, issuer,
 * audience, use and group all hold, and `null` for anything else. Only a
 * genuine token can come back `expired`, which is what allows a refresh.
 *
 * @param {unknown} token
 * @param {{ issuer: string, clientId: string, group: string, now: () => number,
 *   getKey: (kid: string) => Promise<import("node:crypto").KeyObject | null> }} options
 * @returns {Promise<{ claims: Record<string, unknown>, expired: boolean } | null>}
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
    const groups = claims["cognito:groups"];
    if (!Array.isArray(groups) || !groups.includes(group)) return null;
    if (typeof claims.exp !== "number" || !Number.isFinite(claims.exp)) return null;

    const key = await getKey(header.kid);
    if (!key || key.asymmetricKeyType !== "rsa") return null;
    const signed = Buffer.from(`${encodedHeader}.${encodedClaims}`, "ascii");
    if (!verify("RSA-SHA256", signed, key, Buffer.from(encodedSignature, "base64url"))) return null;

    return { claims, expired: now() >= claims.exp };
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
  return result !== null && !result.expired ? result.claims : null;
}
