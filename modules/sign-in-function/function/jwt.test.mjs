import assert from "node:assert/strict";
import { createHmac, generateKeyPairSync, sign } from "node:crypto";
import { test } from "node:test";

import { createKeyStore, inspectIdToken, verifyIdToken } from "./jwt.mjs";

const NOW = 1_800_000_000;
const POOL = "us-east-1_AbCdEf123";
const ISSUER = `https://cognito-idp.us-east-1.amazonaws.com/${POOL}`;
const JWKS_URL = `${ISSUER}/.well-known/jwks.json`;
const CLIENT_ID = "1example23456789client";
const GROUP = "acme-internal";

const b64 = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");

function keyPair(kid) {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  return { kid, privateKey, publicKey, jwk: { ...publicKey.export({ format: "jwk" }), kid, alg: "RS256", use: "sig" } };
}

function signToken(key, claims, header = {}) {
  const head = b64({ kid: key.kid, alg: "RS256", ...header });
  const body = b64(claims);
  const signature = sign("RSA-SHA256", Buffer.from(`${head}.${body}`), key.privateKey).toString("base64url");
  return `${head}.${body}.${signature}`;
}

function idClaims(overrides = {}) {
  return {
    sub: "7f1c8a2e-0000-4000-8000-000000000001",
    "cognito:groups": [GROUP],
    iss: ISSUER,
    "cognito:username": "user-1",
    aud: CLIENT_ID,
    token_use: "id",
    auth_time: NOW - 60,
    exp: NOW + 3600,
    iat: NOW - 60,
    email: "person@example.com",
    ...overrides,
  };
}

function fakeJwks(...keys) {
  const calls = [];
  const state = { keys: keys.map((key) => key.jwk), status: 200 };
  const fetch = async (url, options = {}) => {
    calls.push({ url: String(url), method: options.method ?? "GET" });
    if (state.fail) throw new TypeError("fetch failed");
    return new Response(JSON.stringify({ keys: state.keys }), {
      status: state.status,
      headers: { "content-type": "application/json" },
    });
  };
  return { fetch, calls, state };
}

function options(getKey, overrides = {}) {
  return { issuer: ISSUER, clientId: CLIENT_ID, group: GROUP, now: () => NOW, getKey, ...overrides };
}

test("accepts a valid ID token and returns its claims", async () => {
  const key = keyPair("key-1");
  const jwks = fakeJwks(key);
  const claims = await verifyIdToken(signToken(key, idClaims()), options(createKeyStore({ url: JWKS_URL, fetch: jwks.fetch })));
  assert.equal(claims.sub, "7f1c8a2e-0000-4000-8000-000000000001");
  assert.deepEqual(jwks.calls, [{ url: JWKS_URL, method: "GET" }]);
});

test("a token is expired from its exp second on", async () => {
  const key = keyPair("key-1");
  const getKey = createKeyStore({ url: JWKS_URL, fetch: fakeJwks(key).fetch });
  const token = signToken(key, idClaims({ exp: NOW }));
  assert.equal(await verifyIdToken(token, options(getKey)), null);
  assert.equal((await verifyIdToken(token, options(getKey, { now: () => NOW - 1 }))).exp, NOW);
});

test("inspect tells an expired but genuine token from a bad one", async () => {
  const key = keyPair("key-1");
  const getKey = createKeyStore({ url: JWKS_URL, fetch: fakeJwks(key).fetch });
  const expired = await inspectIdToken(signToken(key, idClaims({ exp: NOW - 1 })), options(getKey));
  assert.equal(expired.expired, true);
  assert.equal(expired.claims.exp, NOW - 1);
  const valid = await inspectIdToken(signToken(key, idClaims()), options(getKey));
  assert.equal(valid.expired, false);
  const other = keyPair("key-1");
  assert.equal(await inspectIdToken(signToken(other, idClaims({ exp: NOW - 1 })), options(getKey)), null);
  assert.equal(await inspectIdToken(signToken(key, idClaims({ exp: NOW - 1, aud: "other" })), options(getKey)), null);
});

test("rejects a token for another client, issuer, use or group", async () => {
  const key = keyPair("key-1");
  const getKey = createKeyStore({ url: JWKS_URL, fetch: fakeJwks(key).fetch });
  for (const overrides of [
    { aud: "another-client" },
    { aud: [CLIENT_ID] },
    { aud: undefined },
    { iss: "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Other" },
    { iss: `${ISSUER}/` },
    { token_use: "access" },
    { token_use: undefined },
    { "cognito:groups": ["another-site"] },
    { "cognito:groups": [] },
    { "cognito:groups": undefined },
    { "cognito:groups": GROUP },
    { "cognito:groups": `["${GROUP}"]` },
    { exp: undefined },
    { exp: `${NOW + 3600}` },
  ]) {
    const token = signToken(key, idClaims(overrides));
    assert.equal(await verifyIdToken(token, options(getKey)), null, JSON.stringify(overrides));
  }
});

test("accepts RS256 only", async () => {
  const key = keyPair("key-1");
  const getKey = createKeyStore({ url: JWKS_URL, fetch: fakeJwks(key).fetch });
  const claims = b64(idClaims());
  const none = `${b64({ kid: "key-1", alg: "none" })}.${claims}.`;
  const hsHead = b64({ kid: "key-1", alg: "HS256" });
  const pem = key.publicKey.export({ format: "pem", type: "spki" });
  const hs256 = `${hsHead}.${claims}.${createHmac("sha256", pem).update(`${hsHead}.${claims}`).digest("base64url")}`;
  const rs512Head = b64({ kid: "key-1", alg: "RS512" });
  const rs512 = `${rs512Head}.${claims}.${sign("RSA-SHA512", Buffer.from(`${rs512Head}.${claims}`), key.privateKey).toString("base64url")}`;
  for (const token of [none, hs256, rs512]) {
    assert.equal(await verifyIdToken(token, options(getKey)), null);
  }
  // A good RS256 signature under a header that names another algorithm is
  // refused by the header check alone.
  for (const alg of ["none", "HS256", "RS512", "rs256", undefined]) {
    const token = signToken(key, idClaims(), { alg });
    assert.equal(await verifyIdToken(token, options(getKey)), null, String(alg));
  }
});

test("rejects a bad signature, a missing kid and a critical header", async () => {
  const key = keyPair("key-1");
  const jwks = fakeJwks(key);
  const getKey = createKeyStore({ url: JWKS_URL, fetch: jwks.fetch });
  const [head, , signature] = signToken(key, idClaims()).split(".");
  const tampered = `${head}.${b64(idClaims({ "cognito:groups": [GROUP, "admins"] }))}.${signature}`;
  assert.equal(await verifyIdToken(tampered, options(getKey)), null);
  assert.equal(jwks.calls.length, 1);
  // A kid that isn't a string is refused before the key store, so it costs no refetch.
  for (const kid of [undefined, 7, ["key-1"], null]) {
    assert.equal(await verifyIdToken(signToken(key, idClaims(), { kid }), options(getKey)), null, String(kid));
  }
  assert.equal(jwks.calls.length, 1);
  assert.equal(await verifyIdToken(signToken(key, idClaims(), { crit: ["exp"] }), options(getKey)), null);
});

test("rejects tokens that aren't three base64url JSON objects", async () => {
  const key = keyPair("key-1");
  const getKey = createKeyStore({ url: JWKS_URL, fetch: fakeJwks(key).fetch });
  const [head, body, signature] = signToken(key, idClaims()).split(".");
  for (const token of [
    undefined,
    "",
    "a.b",
    `${head}.${body}`,
    `${head}.${body}.${signature}.x`,
    `${head}.${body}.${signature}=`,
    `${head}=.${body}.${signature}`,
    `${head}.${body}.${signature.slice(0, -2)}+/`,
    `${Buffer.from("not json").toString("base64url")}.${body}.${signature}`,
    `${b64([1, 2])}.${body}.${signature}`,
    `${head}.${b64(null)}.${signature}`,
  ]) {
    assert.equal(await verifyIdToken(token, options(getKey)), null, String(token));
  }
});

test("an error while getting the key rejects the token", async () => {
  const key = keyPair("key-1");
  const getKey = async () => {
    throw new Error("network down");
  };
  assert.equal(await verifyIdToken(signToken(key, idClaims()), options(getKey)), null);
});

test("the key store fetches the JWKS once and caches it", async () => {
  const key = keyPair("key-1");
  const jwks = fakeJwks(key);
  const getKey = createKeyStore({ url: JWKS_URL, fetch: jwks.fetch });
  const first = await getKey("key-1");
  const second = await getKey("key-1");
  assert.equal(first.asymmetricKeyType, "rsa");
  assert.equal(first, second);
  assert.equal(jwks.calls.length, 1);
});

test("the key store refetches once on an unknown kid", async () => {
  const key = keyPair("key-1");
  const rotated = keyPair("key-2");
  const jwks = fakeJwks(key);
  const getKey = createKeyStore({ url: JWKS_URL, fetch: jwks.fetch });
  await getKey("key-1");
  jwks.state.keys = [key.jwk, rotated.jwk];
  assert.equal((await getKey("key-2")).asymmetricKeyType, "rsa");
  assert.equal(jwks.calls.length, 2);
  assert.equal(await getKey("key-3"), null);
  assert.equal(jwks.calls.length, 3);
});

test("the key store keeps its keys when a refetch fails, and retries a failed first fetch", async () => {
  const key = keyPair("key-1");
  const jwks = fakeJwks(key);
  const getKey = createKeyStore({ url: JWKS_URL, fetch: jwks.fetch });
  jwks.state.status = 500;
  await assert.rejects(getKey("key-1"));
  jwks.state.status = 200;
  assert.ok(await getKey("key-1"));
  jwks.state.fail = true;
  await assert.rejects(getKey("unknown"));
  assert.ok(await getKey("key-1"));
  assert.equal(jwks.calls.length, 3);
});

test("the key store ignores keys that aren't RSA signing keys for RS256", async () => {
  const key = keyPair("key-1");
  const jwks = fakeJwks(key);
  const { publicKey: ec } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  jwks.state.keys = [
    { ...ec.export({ format: "jwk" }), kid: "ec" },
    { ...key.jwk, kid: "enc", use: "enc" },
    { ...key.jwk, kid: "rs512", alg: "RS512" },
    { ...key.jwk, kid: "broken", n: "" },
    { kty: "oct", k: "c2VjcmV0", kid: "oct" },
    null,
    key.jwk,
  ];
  const getKey = createKeyStore({ url: JWKS_URL, fetch: jwks.fetch });
  assert.ok(await getKey("key-1"));
  for (const kid of ["ec", "enc", "rs512", "broken", "oct"]) {
    assert.equal(await getKey(kid), null, kid);
  }
});
