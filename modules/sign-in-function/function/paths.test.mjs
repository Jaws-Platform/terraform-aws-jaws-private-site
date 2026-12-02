import assert from "node:assert/strict";
import { test } from "node:test";

import { rewrite, safeRedirectPath } from "./paths.mjs";

const config = {
  mirrors: {
    paperwork: ["documents/formation/", "documents/compliance/"],
    ledger: ["2026/"],
  },
};

const request = (uri, querystring = "") => ({ method: "GET", uri, querystring, headers: {} });
const rewritten = (uri, querystring) => {
  const { uri: newUri, querystring: newQuery } = rewrite(request(uri, querystring), config);
  return { uri: newUri, querystring: newQuery };
};

test("keeps a path on this site", () => {
  for (const value of ["/", "/docs/", "/docs/a.pdf?x=1&y=2", "/a/b/c", "/?q=%2F%2Fevil"]) {
    assert.equal(safeRedirectPath(value), value);
  }
});

test("refuses a path that leaves the site", () => {
  for (const value of [
    "//evil.example/x",
    "/\\evil.example",
    "https://evil.example",
    "evil.example/x",
    "",
    "///evil.example",
    "/docs\\..\\x",
    "\\\\evil.example",
  ]) {
    assert.equal(safeRedirectPath(value), "/", JSON.stringify(value));
  }
});

test("refuses control characters, spaces and non-ASCII, which browsers strip or rewrite", () => {
  for (const value of ["/\t/evil.example", "/\n/evil.example", "/x\r\nSet-Cookie: a=b", "/\u0000", "/\u007f", "/a b", "/café"]) {
    assert.equal(safeRedirectPath(value), "/", JSON.stringify(value));
  }
});

test("refuses anything that isn't a string", () => {
  for (const value of [undefined, null, 42, ["/docs/"], { p: "/docs/" }]) {
    assert.equal(safeRedirectPath(value), "/");
  }
});

test("rewrites a folder to its index, as static-site does", () => {
  assert.deepEqual(rewritten("/"), { uri: "/index.html", querystring: "" });
  assert.deepEqual(rewritten("/docs/"), { uri: "/docs/index.html", querystring: "" });
  assert.deepEqual(rewritten("/docs"), { uri: "/docs/index.html", querystring: "" });
  assert.deepEqual(rewritten("/docs/a.pdf", "v=2"), { uri: "/docs/a.pdf", querystring: "" });
  assert.deepEqual(rewritten("/v1.0/page"), { uri: "/v1.0/page", querystring: "" });
});

test("strips the mirror prefix under a granted folder and drops the query", () => {
  assert.deepEqual(rewritten("/files/paperwork/documents/formation/a.pdf", "versionId=1"), {
    uri: "/documents/formation/a.pdf",
    querystring: "",
  });
  assert.deepEqual(rewritten("/files/paperwork/documents/compliance/2026/b.pdf"), {
    uri: "/documents/compliance/2026/b.pdf",
    querystring: "",
  });
  assert.deepEqual(rewritten("/files/ledger/2026/q1.csv"), { uri: "/2026/q1.csv", querystring: "" });
});

test("a sub-folder of a granted folder goes to the origin as it is, without a listing", () => {
  assert.deepEqual(rewritten("/files/paperwork/documents/formation/2026/", "list-type=2"), {
    uri: "/documents/formation/2026/",
    querystring: "",
  });
});

test("lists a granted folder, recursively, with only its own prefix", () => {
  assert.deepEqual(rewritten("/files/paperwork/documents/formation/"), {
    uri: "/",
    querystring: "list-type=2&prefix=documents%2Fformation%2F",
  });
  assert.deepEqual(rewritten("/files/ledger/2026/", "prefix=&delimiter=%2F&list-type=1&max-keys=1&start-after=a"), {
    uri: "/",
    querystring: "list-type=2&prefix=2026%2F",
  });
});

test("carries the continuation token, encoded, and nothing else", () => {
  assert.deepEqual(rewritten("/files/paperwork/documents/formation/", "continuation-token=1%2Ba%2Fb%3D%26prefix%3D"), {
    uri: "/",
    querystring: "list-type=2&prefix=documents%2Fformation%2F&continuation-token=1%2Ba%2Fb%3D%26prefix%3D",
  });
  assert.equal(
    rewritten("/files/paperwork/documents/formation/", "continuation-token=").querystring,
    "list-type=2&prefix=documents%2Fformation%2F",
  );
});

test("leaves paths outside every granted folder to the index rewrite", () => {
  assert.deepEqual(rewritten("/files/paperwork/documents/tax/x.pdf"), {
    uri: "/files/paperwork/documents/tax/x.pdf",
    querystring: "",
  });
  assert.deepEqual(rewritten("/files/paperwork/documents/formation"), {
    uri: "/files/paperwork/documents/formation/index.html",
    querystring: "",
  });
  assert.deepEqual(rewritten("/files/paperwork/"), { uri: "/files/paperwork/index.html", querystring: "" });
  assert.deepEqual(rewritten("/files/other/documents/formation/a.pdf"), {
    uri: "/files/other/documents/formation/a.pdf",
    querystring: "",
  });
  assert.deepEqual(rewritten("/files/ledger/documents/formation/a.pdf"), {
    uri: "/files/ledger/documents/formation/a.pdf",
    querystring: "",
  });
});

test("clears the query on every path that isn't a listing", () => {
  for (const [uri, querystring] of [
    ["/docs/", "a=1"],
    ["/docs/a.pdf", "response-content-type=text%2Fhtml"],
    ["/files/paperwork/x", "list-type=2&prefix="],
    ["/files/paperwork/documents/tax/", "list-type=2&prefix=documents%2Ftax%2F"],
    ["/files/paperwork/documents/formation/../tax/", "list-type=2&prefix=documents%2Ftax%2F"],
    ["/files/paperwork/documents/formation/2026/", "list-type=2&prefix=documents%2F"],
  ]) {
    assert.equal(rewritten(uri, querystring).querystring, "", uri);
  }
  assert.equal(rewritten("/files/paperwork/x", "list-type=2&prefix=").uri, "/files/paperwork/x/index.html");
});

test("never strips a mirror path with a dot segment or a backslash", () => {
  for (const uri of [
    "/files/paperwork/documents/formation/../tax/x.pdf",
    "/files/paperwork/documents/formation/./a.pdf",
    "/files/paperwork/documents/formation/%2e%2e/tax/x.pdf",
    "/files/paperwork/documents/formation/%2E./tax/x.pdf",
    "/files/paperwork/documents/formation/..",
    "/files/paperwork/documents/formation/a\\..\\..\\tax\\x.pdf",
    "/files/paperwork/documents/formation/a%5c..%5ctax%5cx.pdf",
  ]) {
    assert.ok(rewritten(uri).uri.startsWith("/files/paperwork/"), uri);
  }
});

test("works with no mirrors", () => {
  assert.deepEqual(rewrite(request("/files/paperwork/documents/formation/a.pdf"), {}).uri, "/files/paperwork/documents/formation/a.pdf");
  assert.deepEqual(rewrite(request("/docs/"), { mirrors: {} }).uri, "/docs/index.html");
});
