/**
 * PKCE (RFC 7636) and the sign-in nonce that binds a callback to the browser
 * that started the sign-in.
 */
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";

const randomValue = () => randomBytes(32).toString("base64url");

/** A PKCE code verifier: 32 random bytes, base64url, so 43 characters. */
export const createVerifier = randomValue;

/** The nonce carried in `state` and in the sign-in cookie: 32 random bytes, base64url. */
export const createNonce = randomValue;

/**
 * The S256 code challenge for a verifier.
 *
 * @param {string} verifier
 * @returns {string}
 */
export function challengeFor(verifier) {
  return createHash("sha256").update(verifier, "ascii").digest("base64url");
}

/**
 * Whether two nonces are the same non-empty string, compared in constant time.
 * Both are hashed first, so the comparison doesn't depend on their lengths.
 *
 * @param {unknown} a
 * @param {unknown} b
 * @returns {boolean}
 */
export function nonceMatches(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a === "" || b === "") return false;
  const digest = (value) => createHash("sha256").update(value, "utf8").digest();
  return timingSafeEqual(digest(a), digest(b));
}
