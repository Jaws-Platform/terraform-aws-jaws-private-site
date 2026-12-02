import assert from "node:assert/strict";
import { copyFileSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { generateKeyPairSync, sign } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

// The files Terraform packages beside config.json.
const SOURCES = ["index.mjs", "handler.mjs", "jwt.mjs", "cookies.mjs", "pkce.mjs", "paths.mjs"];
const ISSUER = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEf123";

const b64 = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");

test("the package's entry point reads config.json and wires fetch, the clock and the log", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "sign-in-function-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  for (const file of SOURCES) copyFileSync(new URL(file, import.meta.url), join(dir, file));
  const config = {
    region: "us-east-1",
    userPoolId: "us-east-1_AbCdEf123",
    clientId: "1example23456789client",
    issuer: ISSUER,
    signInDomain: "sign-in.example.com",
    siteDomain: "internal.example.com",
    group: "acme-internal",
    mirrors: {},
  };
  writeFileSync(join(dir, "config.json"), JSON.stringify(config));

  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const jwk = { ...publicKey.export({ format: "jwk" }), kid: "key-1", alg: "RS256", use: "sig" };
  const fetch = t.mock.method(globalThis, "fetch", async () => new Response(JSON.stringify({ keys: [jwk] })));
  const lines = [];
  t.mock.method(console, "log", (line) => lines.push(line));

  const { handler } = await import(pathToFileURL(join(dir, "index.mjs")).href);

  const now = Math.floor(Date.now() / 1000);
  const token = (exp) => {
    const head = b64({ kid: "key-1", alg: "RS256" });
    const body = b64({
      iss: ISSUER,
      aud: config.clientId,
      token_use: "id",
      "cognito:groups": ["acme-internal"],
      iat: now - 60,
      exp,
    });
    return `${head}.${body}.${sign("RSA-SHA256", Buffer.from(`${head}.${body}`), privateKey).toString("base64url")}`;
  };
  const event = (exp) => ({
    Records: [
      {
        cf: {
          request: {
            uri: "/docs/",
            querystring: "",
            method: "GET",
            headers: { cookie: [{ key: "Cookie", value: `__Host-jaws-id=${token(exp)}` }] },
          },
        },
      },
    ],
  });

  // A token valid for a minute more passes, and one a minute expired doesn't,
  // so the clock is in epoch seconds.
  const passed = await handler(event(now + 60));
  assert.equal(passed.uri, "/docs/index.html");
  assert.equal(fetch.mock.callCount(), 1);
  assert.equal(String(fetch.mock.calls[0].arguments[0]), `${ISSUER}/.well-known/jwks.json`);

  const expired = await handler(event(now - 60));
  assert.equal(expired.status, "302");
  assert.match(expired.headers.location[0].value, /^https:\/\/sign-in\.example\.com\/oauth2\/authorize\?/);

  assert.deepEqual(lines, ['{"outcome":"pass","path":"/docs/"}', '{"outcome":"sign-in","path":"/docs/"}']);
});
