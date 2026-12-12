import assert from "node:assert/strict";
import { createHmac, generateKeyPairSync, randomBytes, randomUUID, sign } from "node:crypto";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";

import { createHandler } from "./handler.mjs";
import { challengeFor } from "./pkce.mjs";

const NOW = 1_800_000_000;
const POOL = "us-east-1_AbCdEf123";
const ISSUER = `https://cognito-idp.us-east-1.amazonaws.com/${POOL}`;
const JWKS_URL = `${ISSUER}/.well-known/jwks.json`;
const CLIENT_ID = "1example23456789client";
const GROUP = "acme-internal";
const EMAIL = "person@example.com";
const TOKEN_URL = "https://sign-in.example.com/oauth2/token";
const CALLBACK_URL = "https://internal.example.com/_auth/callback";
const ATTRIBUTES = "; Path=/; Secure; HttpOnly; SameSite=Lax";
const FAILED = "Sign-in failed. Go back to the site and try again.";
const NOT_IN_GROUP = "This account can't open this site. Sign out at /_auth/sign-out and sign in with another account.";

const config = () => ({
  region: "us-east-1",
  userPoolId: POOL,
  clientId: CLIENT_ID,
  issuer: ISSUER,
  signInDomain: "sign-in.example.com",
  siteDomain: "internal.example.com",
  group: GROUP,
  mirrors: { paperwork: ["documents/formation/", "documents/compliance/"] },
});

// Every value the handler must never log, and every line any handler logged.
// logs_hold_no_secrets checks the one against the other.
const secrets = new Set([EMAIL]);
const allLogs = [];
const secret = (value) => {
  if (typeof value === "string" && value.length >= 8) secrets.add(value);
  return value;
};

const b64 = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");

function keyPair(kid) {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  return { kid, privateKey, publicKey, jwk: { ...publicKey.export({ format: "jwk" }), kid, alg: "RS256", use: "sig" } };
}

function signToken(key, claims, header = {}) {
  const head = b64({ kid: key.kid, alg: "RS256", ...header });
  const body = b64(claims);
  const signature = sign("RSA-SHA256", Buffer.from(`${head}.${body}`), key.privateKey).toString("base64url");
  return secret(`${head}.${body}.${signature}`);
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
    email: EMAIL,
    ...overrides,
  };
}

// A Cognito refresh token is an encrypted JWT: five base64url segments.
const refreshToken = () =>
  secret([b64({ cty: "JWT", enc: "A256GCM", alg: "RSA-OAEP" }), ...[256, 12, 900, 16].map((n) => randomBytes(n).toString("base64url"))].join("."));

const json = (status, body) =>
  new Response(typeof body === "string" ? body : JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });

/**
 * One site: its own key pair and JWKS, a fake fetch that serves the JWKS and
 * Cognito's token endpoint and records every call, and a handler.
 */
function site() {
  const s = { key: keyPair("key-1"), calls: [], logs: [], issued: {}, clock: NOW };
  s.jwks = [s.key.jwk];
  // The JWKS endpoint, as Cognito answers. A test replaces it to fail.
  s.serveJwks = () => json(200, { keys: s.jwks });
  s.token = (overrides = {}, header = {}) => signToken(s.key, idClaims(overrides), header);
  // The token endpoint, as Cognito answers. A test replaces it to fail.
  s.respond = (form) => {
    if (form.get("grant_type") === "authorization_code") {
      s.issued = { id: s.token(), access: s.token({ token_use: "access" }), refresh: refreshToken() };
      return json(200, {
        id_token: s.issued.id,
        access_token: s.issued.access,
        refresh_token: s.issued.refresh,
        expires_in: 3600,
        token_type: "Bearer",
      });
    }
    if (form.get("grant_type") === "refresh_token") {
      s.issued = { id: s.token({ iat: NOW, auth_time: NOW - 7200 }), access: s.token({ token_use: "access" }) };
      return json(200, { id_token: s.issued.id, access_token: s.issued.access, expires_in: 3600, token_type: "Bearer" });
    }
    return json(400, { error: "unsupported_grant_type" });
  };
  const fetch = async (url, init = {}) => {
    const call = {
      url: String(url),
      method: init.method ?? "GET",
      headers: new Headers(init.headers),
      body: init.body === undefined ? undefined : String(init.body),
      signal: init.signal,
    };
    s.calls.push(call);
    if (call.url === JWKS_URL && call.method === "GET") return s.serveJwks(init.signal);
    if (call.url === TOKEN_URL && call.method === "POST") return s.respond(new URLSearchParams(call.body), init.signal);
    return json(404, { message: "not found" });
  };
  const log = (entry) => {
    s.logs.push(entry);
    allLogs.push(entry);
  };
  const handler = createHandler({ config: config(), fetch, now: () => s.clock, log });
  s.run = (request) => handler(viewerRequest(request));
  s.jwksCalls = () => s.calls.filter((call) => call.url === JWKS_URL).length;
  s.tokenCalls = () => s.calls.filter((call) => call.url === TOKEN_URL);
  return s;
}

function viewerRequest({ uri = "/", querystring = "", method = "GET", cookies = [] } = {}) {
  const headers = {
    host: [{ key: "Host", value: "internal.example.com" }],
    "user-agent": [{ key: "User-Agent", value: "test" }],
  };
  if (cookies.length > 0) headers.cookie = cookies.map((value) => ({ key: "Cookie", value: secret(value) }));
  return {
    Records: [
      {
        cf: {
          config: {
            distributionDomainName: "d111111abcdef8.cloudfront.net",
            distributionId: "EDFDVBD6EXAMPLE",
            eventType: "viewer-request",
            requestId: "4TyzHTaYWb1GX1qTfsHhEqV6HUDd_BzoBZnwfnvQc_1oF26ClkoUSEQ==",
          },
          request: { clientIp: "203.0.113.178", headers, method, querystring, uri },
        },
      },
    ],
  };
}

const session = (id, refresh) =>
  [id && `__Host-jaws-id=${id}`, refresh && `__Host-jaws-refresh=${refresh}`].filter(Boolean).join("; ");
const values = (response, name) => (response.headers[name] ?? []).map((entry) => entry.value);
const location = (response) => values(response, "location")[0];
const setCookies = (response) => values(response, "set-cookie");
const form = (call) => Object.fromEntries(new URLSearchParams(call.body));

/** A response the function generated: a status, header keys that match their names, and no-store. */
function assertGenerated(response, status) {
  assert.equal(response.status, status);
  assert.equal(typeof response.statusDescription, "string");
  for (const [name, entries] of Object.entries(response.headers)) {
    for (const entry of entries) assert.equal(entry.key.toLowerCase(), name);
  }
  assert.deepEqual(response.headers["cache-control"], [{ key: "Cache-Control", value: "no-store" }]);
  assert.ok(Buffer.byteLength(response.body ?? "") < 40 * 1024);
}

/** A 302 to the managed login, with a fresh sign-in cookie. Returns what the browser carries. */
function assertSignInRedirect(response, message) {
  assertGenerated(response, "302");
  const url = new URL(location(response));
  assert.equal(`${url.origin}${url.pathname}`, "https://sign-in.example.com/oauth2/authorize", message);
  const cookies = setCookies(response);
  assert.equal(cookies.length, 1, message);
  const match = cookies[0].match(/^__Host-jaws-signin=([A-Za-z0-9_-]{43,})\.([A-Za-z0-9_-]{43,}); Max-Age=600; Path=\/; Secure; HttpOnly; SameSite=Lax$/);
  assert.ok(match, message);
  const [, nonce, verifier] = match;
  const state = url.searchParams.get("state");
  return { url, nonce: secret(nonce), verifier: secret(verifier), state: secret(state), cookie: `__Host-jaws-signin=${nonce}.${verifier}` };
}

function assertSignInFailed(response, message) {
  assertGenerated(response, "400");
  assert.deepEqual(response.headers["content-type"], [{ key: "Content-Type", value: "text/plain" }], message);
  assert.equal(response.body, FAILED, message);
  assert.equal(response.headers.location, undefined, message);
  assert.equal(response.headers["set-cookie"], undefined, message);
}

const encodeState = (value) => secret(b64(value));

test("redirects_without_a_session", async () => {
  const s = site();
  for (const method of ["GET", "HEAD"]) {
    const response = await s.run({ uri: "/docs/", querystring: "a=1&b=two%20words", method });
    const { url, nonce, verifier, state } = assertSignInRedirect(response);
    assert.equal(url.host, "sign-in.example.com");
    assert.equal(url.pathname, "/oauth2/authorize");
    assert.deepEqual([...url.searchParams.keys()].sort(), [
      "client_id",
      "code_challenge",
      "code_challenge_method",
      "redirect_uri",
      "response_type",
      "scope",
      "state",
    ]);
    assert.equal(url.searchParams.get("response_type"), "code");
    assert.equal(url.searchParams.get("client_id"), CLIENT_ID);
    assert.equal(url.searchParams.get("redirect_uri"), CALLBACK_URL);
    assert.equal(url.searchParams.get("scope"), "openid email");
    assert.equal(url.searchParams.get("code_challenge_method"), "S256");
    assert.equal(url.searchParams.get("code_challenge"), challengeFor(verifier));
    assert.match(state, /^[A-Za-z0-9_-]+$/);
    assert.deepEqual(JSON.parse(Buffer.from(state, "base64url").toString("utf8")), {
      n: nonce,
      p: "/docs/?a=1&b=two%20words",
    });
    assert.doesNotMatch(setCookies(response)[0], /domain/i);
  }
  const [first, second] = s.logs;
  assert.deepEqual(first, { outcome: "sign-in", path: "/docs/" });
  assert.deepEqual(second, first);
  assert.equal(s.calls.length, 0);

  const again = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  const once = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  assert.notEqual(again.nonce, once.nonce);
  assert.notEqual(again.verifier, once.verifier);
});

test("answers_401_to_a_post_without_a_session", async () => {
  const s = site();
  const forged = signToken(keyPair("key-1"), idClaims());
  for (const method of ["POST", "PUT", "PATCH", "DELETE", "OPTIONS"]) {
    for (const cookies of [[], [session(forged)], [session(s.token({ exp: NOW }))]]) {
      const response = await s.run({ uri: "/docs/", method, cookies });
      assertGenerated(response, "401");
      assert.equal(response.headers.location, undefined);
      assert.equal(response.headers["set-cookie"], undefined);
    }
  }
  assert.ok(s.logs.every((entry) => entry.outcome === "unauthorized" && entry.path === "/docs/"));
  assert.equal(s.tokenCalls().length, 0);
});

test("passes_a_valid_session", async () => {
  const s = site();
  const result = await s.run({ uri: "/docs/", cookies: ["_ga=GA1.1.1", `theme=dark; ${session(s.token())}`] });
  assert.equal(result.status, undefined);
  assert.equal(result.uri, "/docs/index.html");
  assert.equal(result.method, "GET");
  assert.equal(result.querystring, "");
  assert.deepEqual(s.logs, [{ outcome: "pass", path: "/docs/" }]);

  const head = await s.run({ uri: "/docs/a.pdf", querystring: "v=1", method: "HEAD", cookies: [session(s.token())] });
  assert.equal(head.uri, "/docs/a.pdf");
  assert.equal(head.querystring, "");
  assert.equal(s.tokenCalls().length, 0);
});

test("rejects_another_client", async () => {
  const s = site();
  const token = s.token({ aud: "another-sites-client" });
  assertSignInRedirect(await s.run({ uri: "/docs/", cookies: [session(token, refreshToken())] }));
  assert.equal(s.tokenCalls().length, 0);
  assert.deepEqual(s.logs, [{ outcome: "sign-in", path: "/docs/" }]);
});

test("rejects_another_group", async () => {
  const s = site();
  for (const groups of [["another-site"], [], undefined, `${GROUP}`]) {
    const token = s.token({ "cognito:groups": groups });
    assertSignInRedirect(await s.run({ uri: "/docs/", cookies: [session(token, refreshToken())] }), String(groups));
  }
  assert.equal(s.tokenCalls().length, 0);
});

test("rejects_an_expired_token_without_refresh", async () => {
  const s = site();
  for (const exp of [NOW, NOW - 1, NOW - 86400]) {
    assertSignInRedirect(await s.run({ uri: "/docs/", cookies: [session(s.token({ exp }))] }), String(exp));
  }
  assert.equal(s.tokenCalls().length, 0);
  assert.ok(s.logs.every((entry) => entry.outcome === "sign-in"));
});

test("rejects_forged_tokens", async () => {
  const s = site();
  // A valid request first, so the JWKS is cached, and a minute later, so an
  // unknown kid may refetch it.
  assert.equal((await s.run({ uri: "/a.pdf", cookies: [session(s.token())] })).uri, "/a.pdf");
  assert.equal(s.jwksCalls(), 1);
  s.clock = NOW + 60;

  const claims = b64(idClaims());
  const hsHead = b64({ kid: "key-1", alg: "HS256" });
  const pem = s.key.publicKey.export({ format: "pem", type: "spki" });
  const impostor = keyPair("key-1");
  const forgeries = {
    "alg: none": `${b64({ kid: "key-1", alg: "none" })}.${claims}.`,
    HS256: `${hsHead}.${claims}.${createHmac("sha256", pem).update(`${hsHead}.${claims}`).digest("base64url")}`,
    "an unknown kid": signToken(keyPair("key-unknown"), idClaims()),
    "a bad signature": signToken(impostor, idClaims()),
    "the wrong iss": s.token({ iss: "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Other" }),
    "token_use: access": s.token({ token_use: "access" }),
    "an expired forgery": signToken(impostor, idClaims({ exp: NOW - 60 })),
  };
  // Each carries a refresh cookie the token endpoint would honor: a forged
  // token signs in again, and never gets a refresh.
  for (const [name, token] of Object.entries(forgeries)) {
    secret(token);
    assertSignInRedirect(await s.run({ uri: "/a.pdf", cookies: [session(token, refreshToken())] }), name);
  }
  assert.equal(s.jwksCalls(), 2, "the unknown kid refetches the JWKS once");
  assert.equal(s.tokenCalls().length, 0);
  assert.deepEqual(s.logs.slice(1).map((entry) => entry.outcome), Array(7).fill("sign-in"));
});

test("refreshes_an_expired_token", async () => {
  const s = site();
  const refresh = refreshToken();
  const response = await s.run({
    uri: "/docs/report.pdf",
    querystring: "v=2&x=%2F",
    cookies: [session(s.token({ exp: NOW }), refresh)],
  });
  assertGenerated(response, "302");
  assert.equal(location(response), "/docs/report.pdf?v=2&x=%2F");
  const calls = s.tokenCalls();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, "POST");
  assert.equal(calls[0].headers.get("content-type"), "application/x-www-form-urlencoded");
  assert.deepEqual(form(calls[0]), { grant_type: "refresh_token", client_id: CLIENT_ID, refresh_token: refresh });
  assert.deepEqual(setCookies(response), [`__Host-jaws-id=${s.issued.id}; Max-Age=43200${ATTRIBUTES}`]);
  assert.deepEqual(s.logs, [{ outcome: "refreshed", path: "/docs/report.pdf" }]);

  // The browser's next request carries the new cookie, and passes.
  const next = await s.run({ uri: "/docs/report.pdf", querystring: "v=2&x=%2F", cookies: [session(s.issued.id, refresh)] });
  assert.equal(next.uri, "/docs/report.pdf");
  assert.equal(s.tokenCalls().length, 1);

  // The path it sends the browser back to stays on the site.
  const offSite = await s.run({ uri: "//evil.example/x", cookies: [session(s.token({ exp: NOW }), refresh)] });
  assert.equal(location(offSite), "/");
});

test("a_failed_refresh_signs_in_again", async () => {
  const s = site();
  const failures = {
    "invalid_grant": () => json(400, { error: "invalid_grant" }),
    "a server error": () => json(500, "<html>oops</html>"),
    "a body that isn't JSON": () => json(200, "not json"),
    "no ID token": () => json(200, { access_token: s.token({ token_use: "access" }) }),
    "a token without the group": () => json(200, { id_token: s.token({ "cognito:groups": ["another-site"] }) }),
    "an expired token": () => json(200, { id_token: s.token({ exp: NOW }) }),
    "a token from another key": () => json(200, { id_token: signToken(keyPair("key-1"), idClaims()) }),
    "a network error": () => {
      throw new TypeError("fetch failed");
    },
  };
  for (const [name, respond] of Object.entries(failures)) {
    s.respond = respond;
    const response = await s.run({ uri: "/docs/", cookies: [session(s.token({ exp: NOW - 5 }), refreshToken())] });
    assertSignInRedirect(response, name);
    assert.equal(s.logs.at(-1).outcome, "refresh-failed", name);
  }
  assert.equal(s.tokenCalls().length, Object.keys(failures).length);

  // A request that isn't a GET or HEAD falls through to the 401.
  s.respond = failures.invalid_grant;
  const post = await s.run({ uri: "/docs/", method: "POST", cookies: [session(s.token({ exp: NOW - 5 }), refreshToken())] });
  assertGenerated(post, "401");
  assert.equal(post.headers.location, undefined);
});

test("callback_signs_in", async () => {
  const s = site();
  const start = assertSignInRedirect(await s.run({ uri: "/docs/", querystring: "a=1" }));
  const code = secret(randomUUID());
  const response = await s.run({
    uri: "/_auth/callback",
    querystring: `code=${code}&state=${start.state}`,
    cookies: [start.cookie],
  });
  assertGenerated(response, "302");
  assert.equal(location(response), "/docs/?a=1");

  const calls = s.tokenCalls();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, "POST");
  assert.equal(calls[0].headers.get("content-type"), "application/x-www-form-urlencoded");
  assert.deepEqual(form(calls[0]), {
    grant_type: "authorization_code",
    client_id: CLIENT_ID,
    code,
    redirect_uri: CALLBACK_URL,
    code_verifier: start.verifier,
  });
  assert.equal(challengeFor(form(calls[0]).code_verifier), start.url.searchParams.get("code_challenge"));

  assert.deepEqual(setCookies(response), [
    `__Host-jaws-id=${s.issued.id}; Max-Age=43200${ATTRIBUTES}`,
    `__Host-jaws-refresh=${s.issued.refresh}; Max-Age=43200${ATTRIBUTES}`,
    `__Host-jaws-signin=; Max-Age=0${ATTRIBUTES}`,
  ]);
  assert.deepEqual(s.logs.at(-1), { outcome: "signed-in", path: "/_auth/callback" });

  // The new session passes.
  const next = await s.run({ uri: "/docs/", querystring: "a=1", cookies: [session(s.issued.id, s.issued.refresh)] });
  assert.equal(next.uri, "/docs/index.html");
});

test("a slow first code exchange still opens the requested page on the first callback", async () => {
  const s = site();
  const respond = s.respond;
  s.respond = async (form, signal) => {
    // The first fetch on a cold instance can take longer than two seconds.
    await delay(2300, undefined, { signal });
    return respond(form);
  };
  const start = assertSignInRedirect(await s.run({ uri: "/docs/", querystring: "a=1" }));
  const response = await s.run({
    uri: "/_auth/callback",
    querystring: `code=${secret(randomUUID())}&state=${start.state}`,
    cookies: [start.cookie],
  });
  assertGenerated(response, "302");
  assert.equal(location(response), "/docs/?a=1");
  assert.equal(s.tokenCalls().length, 1);
  assert.equal(s.jwksCalls(), 1);
  assert.equal(s.calls[0].signal, s.calls[1].signal, "the key lookup shares the exchange deadline");
  const cookies = setCookies(response).map((cookie) => cookie.split(";")[0]);
  assert.equal((await s.run({ uri: "/docs/", cookies })).uri, "/docs/index.html");
});

test("callback_rejects_a_state_mismatch", async () => {
  const s = site();
  const start = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  const other = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  const code = secret(randomUUID());
  const cases = {
    "another sign-in's state": { querystring: `code=${code}&state=${other.state}`, cookies: [start.cookie] },
    "no sign-in cookie": { querystring: `code=${code}&state=${start.state}`, cookies: [] },
    "no state": { querystring: `code=${code}`, cookies: [start.cookie] },
    "no code": { querystring: `state=${start.state}`, cookies: [start.cookie] },
    "an error from Cognito": { querystring: `error=access_denied&state=${start.state}`, cookies: [start.cookie] },
    "a state that isn't JSON": { querystring: `code=${code}&state=${secret(Buffer.from("not json!").toString("base64url"))}`, cookies: [start.cookie] },
    "a state without a nonce": { querystring: `code=${code}&state=${encodeState({ p: "/" })}`, cookies: [start.cookie] },
    "a state with an empty nonce": { querystring: `code=${code}&state=${encodeState({ n: "", p: "/" })}`, cookies: [`__Host-jaws-signin=.${start.verifier}`] },
    "a state that isn't base64url": { querystring: `code=${code}&state=${encodeURIComponent(`{"n":"${start.nonce}","p":"/"}`)}`, cookies: [start.cookie] },
    "a cookie without a verifier": { querystring: `code=${code}&state=${start.state}`, cookies: [`__Host-jaws-signin=${start.nonce}`] },
    "a cookie with an empty verifier": { querystring: `code=${code}&state=${start.state}`, cookies: [`__Host-jaws-signin=${start.nonce}.`] },
    "a POST": { querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie], method: "POST" },
  };
  for (const [name, request] of Object.entries(cases)) {
    assertSignInFailed(await s.run({ uri: "/_auth/callback", ...request }), name);
    assert.equal(s.logs.at(-1).outcome, "callback-bad-state", name);
  }
  assert.equal(s.tokenCalls().length, 0);
});

test("callback_fails_closed", async () => {
  const s = site();
  const failures = {
    "invalid_grant": () => json(400, { error: "invalid_grant" }),
    "a body that isn't JSON": () => json(200, "<html></html>"),
    "no refresh token": () => json(200, { id_token: s.token() }),
    "no ID token": () => json(200, { refresh_token: refreshToken() }),
    "a network error": () => {
      throw new TypeError("fetch failed");
    },
    "a refresh token that would break the cookie": () => json(200, { id_token: s.token(), refresh_token: "a; Domain=example.com" }),
  };
  const rejected = {
    "an expired token without the group": () =>
      json(200, { id_token: s.token({ "cognito:groups": [], exp: NOW }), refresh_token: refreshToken() }),
    "a token for another client": () => json(200, { id_token: s.token({ aud: "other" }), refresh_token: refreshToken() }),
    "an expired token": () => json(200, { id_token: s.token({ exp: NOW }), refresh_token: refreshToken() }),
    "a token from another key": () => json(200, { id_token: signToken(keyPair("key-1"), idClaims()), refresh_token: refreshToken() }),
  };
  for (const [outcome, cases] of [["callback-exchange-failed", failures], ["callback-token-rejected", rejected]]) {
    for (const [name, respond] of Object.entries(cases)) {
      s.respond = respond;
      const start = assertSignInRedirect(await s.run({ uri: "/docs/" }));
      const code = secret(randomUUID());
      const response = await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie] });
      assertSignInFailed(response, name);
      assert.equal(s.logs.at(-1).outcome, outcome, name);
    }
  }
});

test("callback_refuses_an_account_outside_the_group", async () => {
  const s = site();
  for (const groups of [["another-site"], [], undefined]) {
    s.respond = () => json(200, { id_token: s.token({ "cognito:groups": groups }), refresh_token: refreshToken() });
    const start = assertSignInRedirect(await s.run({ uri: "/docs/" }));
    const code = secret(randomUUID());
    const response = await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie] });
    assertGenerated(response, "403");
    assert.deepEqual(response.headers["content-type"], [{ key: "Content-Type", value: "text/plain" }]);
    assert.equal(response.body, NOT_IN_GROUP);
    assert.equal(response.headers.location, undefined);
    assert.equal(response.headers["set-cookie"], undefined);
    assert.deepEqual(s.logs.at(-1), { outcome: "callback-not-in-group", path: "/_auth/callback" });
  }
});

test("callback_refuses_off_site_paths", async () => {
  const s = site();
  for (const p of ["//evil.example/x", "/\\evil.example", "https://evil.example", "evil.example/x"]) {
    const start = assertSignInRedirect(await s.run({ uri: "/docs/" }));
    const state = encodeState({ n: start.nonce, p });
    const code = secret(randomUUID());
    const response = await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${state}`, cookies: [start.cookie] });
    assertGenerated(response, "302");
    assert.equal(location(response), "/", p);
    assert.equal(setCookies(response).length, 3, p);
  }
});

test("signs_out", async () => {
  const s = site();
  for (const cookies of [[session(s.token(), refreshToken())], []]) {
    const response = await s.run({ uri: "/_auth/sign-out", cookies });
    assertGenerated(response, "302");
    assert.equal(
      location(response),
      "https://sign-in.example.com/logout?client_id=1example23456789client&logout_uri=https%3A%2F%2Finternal.example.com%2F",
    );
    assert.deepEqual(setCookies(response), [
      `__Host-jaws-id=; Max-Age=0${ATTRIBUTES}`,
      `__Host-jaws-refresh=; Max-Age=0${ATTRIBUTES}`,
    ]);
  }
  assert.equal(s.calls.length, 0);
  assert.deepEqual(s.logs, Array(2).fill({ outcome: "signed-out", path: "/_auth/sign-out" }));
});

test("serves_a_mirror_file", async () => {
  const s = site();
  const result = await s.run({
    uri: "/files/paperwork/documents/formation/a.pdf",
    querystring: "versionId=abc",
    cookies: [session(s.token())],
  });
  assert.equal(result.uri, "/documents/formation/a.pdf");
  assert.equal(result.querystring, "");
  assert.deepEqual(s.logs, [{ outcome: "pass", path: "/files/paperwork/documents/formation/a.pdf" }]);
});

test("lists_a_granted_folder", async () => {
  const s = site();
  const result = await s.run({
    uri: "/files/paperwork/documents/formation/",
    querystring: "continuation-token=abc&evil=1",
    cookies: [session(s.token())],
  });
  assert.equal(result.uri, "/");
  assert.equal(result.querystring, "list-type=2&prefix=documents%2Fformation%2F&continuation-token=abc");
});

test("listing_ignores_viewer_prefix", async () => {
  const s = site();
  const result = await s.run({
    uri: "/files/paperwork/documents/formation/",
    querystring: "prefix=documents%2F&delimiter=%2F&list-type=1&prefix=%2F",
    cookies: [session(s.token())],
  });
  assert.equal(result.uri, "/");
  assert.equal(result.querystring, "list-type=2&prefix=documents%2Fformation%2F");
  assert.deepEqual(new URLSearchParams(result.querystring).getAll("prefix"), ["documents/formation/"]);
  assert.equal(new URLSearchParams(result.querystring).has("delimiter"), false);
});

test("leaves_an_ungranted_folder_alone", async () => {
  const s = site();
  const cookies = [session(s.token())];
  const file = await s.run({ uri: "/files/paperwork/documents/tax/x.pdf", cookies });
  assert.equal(file.uri, "/files/paperwork/documents/tax/x.pdf");
  const folder = await s.run({ uri: "/files/paperwork/documents/tax/", querystring: "list-type=2", cookies });
  assert.equal(folder.uri, "/files/paperwork/documents/tax/index.html");
  assert.equal(folder.querystring, "");
  const escape = await s.run({ uri: "/files/paperwork/documents/formation/../tax/x.pdf", cookies });
  assert.equal(escape.uri, "/files/paperwork/documents/formation/../tax/x.pdf");
});

test("an_unrecognized_mirror_path_loses_its_query", async () => {
  const s = site();
  const cookies = [session(s.token())];
  const result = await s.run({ uri: "/files/paperwork/x", querystring: "list-type=2&prefix=", cookies });
  assert.equal(result.uri, "/files/paperwork/x/index.html");
  assert.equal(result.querystring, "");
  const other = await s.run({ uri: "/files/other-mirror/documents/", querystring: "list-type=2&prefix=documents%2F", cookies });
  assert.equal(other.uri, "/files/other-mirror/documents/index.html");
  assert.equal(other.querystring, "");
});

test("bounds_jwks_refetches", async () => {
  const s = site();
  assert.equal((await s.run({ uri: "/a.pdf", cookies: [session(s.token())] })).uri, "/a.pdf");
  assert.equal(s.jwksCalls(), 1);
  const forged = () => session(signToken(keyPair("key-unknown"), idClaims()));
  // Within a minute of the cold load: no refetch.
  assertSignInRedirect(await s.run({ uri: "/a.pdf", cookies: [forged()] }));
  assert.equal(s.jwksCalls(), 1);
  // Two unknown kids in a row, a minute on: one refetch.
  s.clock = NOW + 60;
  assertSignInRedirect(await s.run({ uri: "/a.pdf", cookies: [forged()] }));
  assertSignInRedirect(await s.run({ uri: "/a.pdf", cookies: [forged()] }));
  assert.equal(s.jwksCalls(), 2);
  // Once the clock passes a minute from that refetch, another is allowed.
  s.clock = NOW + 120;
  assertSignInRedirect(await s.run({ uri: "/a.pdf", cookies: [forged()] }));
  assert.equal(s.jwksCalls(), 3);
  // Valid sessions pass all along.
  assert.equal((await s.run({ uri: "/a.pdf", cookies: [session(s.token())] })).uri, "/a.pdf");
  assert.equal(s.jwksCalls(), 3);
});

test("a_hung_fetch_fails_closed", async (t) => {
  // Fire each timeout on the next turn so a hung fetch fails promptly.
  const timeouts = [];
  t.mock.method(AbortSignal, "timeout", (ms) => {
    timeouts.push(ms);
    const controller = new AbortController();
    setImmediate(() => controller.abort(new DOMException("The operation timed out.", "TimeoutError")));
    return controller.signal;
  });
  // A fetch that never answers, but honors its abort signal.
  const hang = (signal) =>
    new Promise((resolve, reject) => {
      signal.addEventListener("abort", () => reject(signal.reason), { once: true });
    });

  // The callback: Cognito's token endpoint hangs, and the sign-in fails with the 400 page.
  const s = site();
  s.respond = (form, signal) => hang(signal);
  const start = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  const code = secret(randomUUID());
  assertSignInFailed(await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie] }));
  assert.equal(s.logs.at(-1).outcome, "callback-timeout");
  assert.equal(s.tokenCalls().length, 1, "never replay the code");

  // A slow key lookup gets only the time left after the exchange.
  const lookup = site();
  lookup.serveJwks = hang;
  const login = assertSignInRedirect(await lookup.run({ uri: "/" }));
  assertSignInFailed(await lookup.run({
    uri: "/_auth/callback",
    querystring: `code=${secret(randomUUID())}&state=${login.state}`,
    cookies: [login.cookie],
  }));
  assert.equal(lookup.logs.at(-1).outcome, "callback-timeout");
  assert.equal(lookup.calls.length, 2);
  assert.equal(lookup.calls[0].signal, lookup.calls[1].signal);

  // A refresh: the token endpoint hangs, and the browser is sent to sign in.
  assertSignInRedirect(await s.run({ uri: "/docs/", cookies: [session(s.token({ exp: NOW }), refreshToken())] }));
  assert.equal(s.logs.at(-1).outcome, "refresh-failed");

  // A cold instance whose JWKS request hangs: the session can't be checked, so it signs in again.
  const cold = site();
  cold.serveJwks = (signal) => hang(signal);
  assertSignInRedirect(await cold.run({ uri: "/docs/", cookies: [session(cold.token())] }));
  assert.equal(cold.logs.at(-1).outcome, "sign-in");

  const calls = [...s.calls, ...cold.calls];
  assert.equal(calls.length, 4);
  assert.ok(calls.every((call) => call.signal instanceof AbortSignal));
  assert.deepEqual(timeouts, [4000, 4000, 2000, 2000, 2000]);
});

test("fetches_the_jwks_once", async () => {
  const s = site();
  assert.equal((await s.run({ uri: "/a/", cookies: [session(s.token())] })).uri, "/a/index.html");
  assert.equal((await s.run({ uri: "/b/", cookies: [session(s.token())] })).uri, "/b/index.html");
  assert.equal(s.jwksCalls(), 1);
  assert.equal(s.calls.length, 1);
});

test("fails_closed_on_an_unexpected_error", async () => {
  const s = site();
  const event = viewerRequest({ uri: "/docs/", cookies: [session(s.token())] });
  delete event.Records[0].cf.request.uri;
  const response = await createHandler({ config: config(), fetch: async () => json(200, { keys: s.jwks }), now: () => NOW, log: (entry) => { s.logs.push(entry); allLogs.push(entry); } })(event);
  assertGenerated(response, "500");
  assert.equal(response.headers.location, undefined);
  assert.equal(response.headers["set-cookie"], undefined);
  assert.deepEqual(s.logs, [{ outcome: "error", path: null }]);
});

test("logs_hold_no_secrets", async (t) => {
  const consoleCalls = ["log", "info", "warn", "error", "debug"].map((name) => t.mock.method(console, name, () => {}));

  // Every flow once more, so this test stands on its own.
  const s = site();
  const start = assertSignInRedirect(await s.run({ uri: "/docs/", querystring: "a=1" }));
  const code = secret(randomUUID());
  await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie] });
  const { id, refresh } = s.issued;
  await s.run({ uri: "/docs/", cookies: [session(id, refresh)] });
  await s.run({ uri: "/files/paperwork/documents/formation/", querystring: `continuation-token=${secret(randomUUID())}`, cookies: [session(id, refresh)] });
  await s.run({ uri: "/docs/", cookies: [session(s.token({ exp: NOW }), refresh)] });
  s.respond = () => json(400, { error: "invalid_grant" });
  await s.run({ uri: "/docs/", cookies: [session(s.token({ exp: NOW }), refresh)] });
  await s.run({ uri: "/docs/", cookies: [session(signToken(keyPair("key-x"), idClaims()), refresh)] });
  await s.run({ uri: "/docs/", method: "POST", cookies: [session(id, refresh)] });
  await s.run({ uri: "/docs/", method: "POST" });
  await s.run({ uri: "/_auth/callback", querystring: `code=${code}&state=${start.state}`, cookies: [start.cookie] });
  await s.run({ uri: "/_auth/sign-out", cookies: [session(id, refresh)] });
  s.respond = () => json(200, { id_token: s.token({ "cognito:groups": [] }), refresh_token: refreshToken() });
  const outsider = assertSignInRedirect(await s.run({ uri: "/docs/" }));
  await s.run({ uri: "/_auth/callback", querystring: `code=${secret(randomUUID())}&state=${outsider.state}`, cookies: [outsider.cookie] });
  assert.equal(s.logs.at(-1).outcome, "callback-not-in-group");

  for (const mock of consoleCalls) assert.equal(mock.mock.callCount(), 0, "the handler writes through log only");
  assert.ok(allLogs.length >= 10);
  for (const entry of allLogs) {
    assert.deepEqual(Object.keys(entry).sort(), ["outcome", "path"]);
    assert.match(entry.outcome, /^[a-z-]+$/);
    const line = JSON.stringify(entry);
    for (const value of secrets) {
      assert.ok(!line.includes(value), `a log line holds a secret: ${line}`);
    }
    assert.doesNotMatch(line, /@|eyJ|code=|state=|token=/);
  }
});
