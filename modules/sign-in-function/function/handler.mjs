/**
 * The viewer-request handler: every request to a private site comes through
 * here before CloudFront looks at its cache or its origin.
 *
 * In order (the spec's "What a request goes through"):
 *   1. `/_auth/callback` trades Cognito's code for tokens and sets the session,
 *      or answers 403 to an account that isn't in the site's group.
 *   2. `/_auth/sign-out` clears the session and signs out of Cognito.
 *   3. A valid ID token passes, after the URI rewrites in paths.mjs.
 *   4. An expired, otherwise valid ID token with a refresh token is refreshed,
 *      and the browser is sent back to the same path and query.
 *   5. Anything else is sent to Cognito's managed login, or gets a 401 if it
 *      isn't a GET or HEAD.
 *
 * It logs one line per request, `{ outcome, path }`, and nothing else: never a
 * cookie, a token, a code, a state, a verifier or an email.
 */
import { parseCookies, setCookie } from "./cookies.mjs";
import { FETCH_TIMEOUT_MS, createKeyStore, inspectIdToken, verifyIdToken } from "./jwt.mjs";
import { rewrite, safeRedirectPath } from "./paths.mjs";
import { challengeFor, createNonce, createVerifier, nonceMatches } from "./pkce.mjs";

const ID_COOKIE = "__Host-jaws-id";
const REFRESH_COOKIE = "__Host-jaws-refresh";
const SIGN_IN_COOKIE = "__Host-jaws-signin";
const SESSION_SECONDS = 43200;
const SIGN_IN_SECONDS = 600;
// The first token exchange on a cold instance can exceed two seconds. Share
// four seconds with the signing-key lookup, leaving one for local work.
const CALLBACK_TIMEOUT_MS = 4000;

const CALLBACK_PATH = "/_auth/callback";
const SIGN_OUT_PATH = "/_auth/sign-out";

const SIGN_IN_FAILED = "Sign-in failed. Go back to the site and try again.";
const NOT_IN_GROUP =
  "This account can't open this site. Sign out at /_auth/sign-out and sign in with another account.";
const BASE64URL = /^[A-Za-z0-9_-]+$/;
// The sign-in cookie: `<nonce>.<verifier>`, both base64url.
const SIGN_IN_VALUE = /^([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)$/;

const noStore = () => [{ key: "Cache-Control", value: "no-store" }];

function redirect(location, cookies = []) {
  const headers = {
    location: [{ key: "Location", value: location }],
    "cache-control": noStore(),
  };
  if (cookies.length > 0) headers["set-cookie"] = cookies.map((value) => ({ key: "Set-Cookie", value }));
  return { status: "302", statusDescription: "Found", headers };
}

function plainText(status, statusDescription, body) {
  return {
    status,
    statusDescription,
    headers: {
      "content-type": [{ key: "Content-Type", value: "text/plain" }],
      "cache-control": noStore(),
    },
    body,
  };
}

const pathAndQuery = (request) => (request.querystring ? `${request.uri}?${request.querystring}` : request.uri);

/** The `state` a sign-in carried: `{ n, p }` as base64url JSON, or null. */
function decodeState(value) {
  if (typeof value !== "string" || !BASE64URL.test(value)) return null;
  try {
    const state = JSON.parse(Buffer.from(value, "base64url").toString("utf8"));
    if (state === null || typeof state !== "object" || typeof state.n !== "string" || typeof state.p !== "string") {
      return null;
    }
    return state;
  } catch {
    return null;
  }
}

/**
 * @param {{
 *   config: { region: string, userPoolId: string, clientId: string, issuer: string, signInDomain: string,
 *     siteDomain: string, group: string, mirrors: Record<string, string[]> },
 *   fetch: typeof globalThis.fetch,
 *   now: () => number,
 *   log: (entry: { outcome: string, path: string | null }) => void,
 * }} dependencies
 * @returns {(event: any) => Promise<object>} a Lambda@Edge viewer-request handler
 */
export function createHandler({ config, fetch, now, log }) {
  const getKey = createKeyStore({ url: `${config.issuer}/.well-known/jwks.json`, fetch, now });
  const verifyOptions = { issuer: config.issuer, clientId: config.clientId, group: config.group, now, getKey };
  const tokenUrl = `https://${config.signInDomain}/oauth2/token`;
  const redirectUri = `https://${config.siteDomain}${CALLBACK_PATH}`;
  const signOutUrl =
    `https://${config.signInDomain}/logout?client_id=${encodeURIComponent(config.clientId)}` +
    `&logout_uri=${encodeURIComponent(`https://${config.siteDomain}/`)}`;

  /**
   * Cognito's token endpoint: the parsed JSON of a 2xx answer, or null for any
   * failure, including a timeout.
   */
  async function tokenEndpoint(params, signal = AbortSignal.timeout(FETCH_TIMEOUT_MS)) {
    try {
      const response = await fetch(tokenUrl, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams(params).toString(),
        signal,
      });
      if (!response.ok) return null;
      const body = await response.json();
      return body !== null && typeof body === "object" ? body : null;
    } catch {
      return null;
    }
  }

  /** Step 5 for a GET or HEAD: a fresh state and PKCE verifier, and a 302 to the managed login. */
  function signIn(request) {
    const nonce = createNonce();
    const verifier = createVerifier();
    const state = Buffer.from(JSON.stringify({ n: nonce, p: pathAndQuery(request) }), "utf8").toString("base64url");
    const query = new URLSearchParams({
      response_type: "code",
      client_id: config.clientId,
      redirect_uri: redirectUri,
      scope: "openid email",
      code_challenge: challengeFor(verifier),
      code_challenge_method: "S256",
      state,
    });
    return redirect(`https://${config.signInDomain}/oauth2/authorize?${query}`, [
      setCookie(SIGN_IN_COOKIE, `${nonce}.${verifier}`, SIGN_IN_SECONDS),
    ]);
  }

  /** Step 5: sign in again, or a 401 for a request a redirect can't serve. */
  function unauthenticated(request) {
    const readOnly = request.method === "GET" || request.method === "HEAD";
    return readOnly ? signIn(request) : plainText("401", "Unauthorized", "Sign in to the site first.");
  }

  /** Step 1. Returns `[outcome, response]`. */
  async function callback(request, cookies) {
    const failed = (outcome) => [outcome, plainText("400", "Bad Request", SIGN_IN_FAILED)];

    const query = new URLSearchParams(request.querystring);
    const code = query.get("code");
    const state = decodeState(query.get("state"));
    const signInCookie = SIGN_IN_VALUE.exec(cookies.get(SIGN_IN_COOKIE) ?? "");
    if (request.method !== "GET" || !code || state === null || signInCookie === null) return failed("callback-bad-state");
    const [, nonce, verifier] = signInCookie;
    if (!nonceMatches(state.n, nonce)) return failed("callback-bad-state");

    const signal = AbortSignal.timeout(CALLBACK_TIMEOUT_MS);
    const tokens = await tokenEndpoint({
      grant_type: "authorization_code",
      client_id: config.clientId,
      code,
      redirect_uri: redirectUri,
      code_verifier: verifier,
    }, signal);
    if (tokens === null || typeof tokens.id_token !== "string" || typeof tokens.refresh_token !== "string") {
      return failed(signal.aborted ? "callback-timeout" : "callback-exchange-failed");
    }
    const checked = await inspectIdToken(tokens.id_token, {
      ...verifyOptions,
      getKey: (kid) => getKey(kid, signal),
    });
    if (signal.aborted) return failed("callback-timeout");
    // Signed in, but not a member of this site's group: say so, rather than
    // send them round the sign-in again.
    if (checked?.status === "not-in-group") {
      return ["callback-not-in-group", plainText("403", "Forbidden", NOT_IN_GROUP)];
    }
    if (checked?.status !== "valid") return failed("callback-token-rejected");

    let sessionCookies;
    try {
      sessionCookies = [
        setCookie(ID_COOKIE, tokens.id_token, SESSION_SECONDS),
        setCookie(REFRESH_COOKIE, tokens.refresh_token, SESSION_SECONDS),
        setCookie(SIGN_IN_COOKIE, "", 0),
      ];
    } catch {
      return failed("callback-exchange-failed");
    }
    return ["signed-in", redirect(safeRedirectPath(state.p), sessionCookies)];
  }

  /** Step 4: a new ID token's Set-Cookie value, or null if the refresh failed. */
  async function refresh(refreshToken) {
    const tokens = await tokenEndpoint({
      grant_type: "refresh_token",
      client_id: config.clientId,
      refresh_token: refreshToken,
    });
    if (tokens === null || (await verifyIdToken(tokens.id_token, verifyOptions)) === null) return null;
    try {
      return setCookie(ID_COOKIE, tokens.id_token, SESSION_SECONDS);
    } catch {
      return null;
    }
  }

  /** Every step, in order. Returns `[outcome, request or response]`. */
  async function route(request) {
    const cookies = parseCookies(request.headers);

    if (request.uri === CALLBACK_PATH) return callback(request, cookies);

    if (request.uri === SIGN_OUT_PATH) {
      return ["signed-out", redirect(signOutUrl, [setCookie(ID_COOKIE, "", 0), setCookie(REFRESH_COOKIE, "", 0)])];
    }

    const idToken = cookies.get(ID_COOKIE);
    const session = idToken === undefined ? null : await inspectIdToken(idToken, verifyOptions);
    if (session?.status === "valid") return ["pass", rewrite(request, config)];

    const refreshToken = cookies.get(REFRESH_COOKIE);
    if (session?.status === "expired" && refreshToken) {
      const idCookie = await refresh(refreshToken);
      if (idCookie !== null) return ["refreshed", redirect(safeRedirectPath(pathAndQuery(request)), [idCookie])];
      return ["refresh-failed", unauthenticated(request)];
    }

    const response = unauthenticated(request);
    return [response.status === "401" ? "unauthorized" : "sign-in", response];
  }

  return async function handler(event) {
    const request = event?.Records?.[0]?.cf?.request;
    const path = typeof request?.uri === "string" ? request.uri : null;
    let outcome;
    let result;
    try {
      [outcome, result] = await route(request);
    } catch {
      // A bug, not a decision. Fail closed, and keep the error's message, which
      // could quote a request value, out of the logs.
      [outcome, result] = ["error", plainText("500", "Internal Server Error", "Something went wrong.")];
    }
    log({ outcome, path });
    return result;
  };
}
