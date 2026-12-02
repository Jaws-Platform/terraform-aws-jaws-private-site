import assert from "node:assert/strict";
import { test } from "node:test";

import { challengeFor, createNonce, createVerifier, nonceMatches } from "./pkce.mjs";

const BASE64URL_32_BYTES = /^[A-Za-z0-9_-]{43}$/;

test("a verifier is 32 random bytes in base64url", () => {
  const verifier = createVerifier();
  assert.match(verifier, BASE64URL_32_BYTES);
  assert.equal(Buffer.from(verifier, "base64url").length, 32);
});

test("verifiers and nonces never repeat", () => {
  const values = new Set();
  for (let i = 0; i < 200; i += 1) {
    values.add(createVerifier());
    values.add(createNonce());
  }
  assert.equal(values.size, 400);
});

test("a nonce is 32 random bytes in base64url", () => {
  assert.match(createNonce(), BASE64URL_32_BYTES);
});

test("the challenge is the S256 of the verifier (RFC 7636, appendix B)", () => {
  assert.equal(
    challengeFor("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
    "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
  );
});

test("nonces match only when equal", () => {
  const nonce = createNonce();
  assert.equal(nonceMatches(nonce, `${nonce}`), true);
  assert.equal(nonceMatches(nonce, createNonce()), false);
  assert.equal(nonceMatches(nonce, nonce.slice(1)), false);
  assert.equal(nonceMatches(nonce, `${nonce}x`), false);
});

test("an empty or missing nonce matches nothing", () => {
  assert.equal(nonceMatches("", ""), false);
  assert.equal(nonceMatches(undefined, undefined), false);
  assert.equal(nonceMatches(createNonce(), undefined), false);
  assert.equal(nonceMatches(null, createNonce()), false);
  assert.equal(nonceMatches(42, 42), false);
});
