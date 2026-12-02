import assert from "node:assert/strict";
import { test } from "node:test";

import { parseCookies, setCookie } from "./cookies.mjs";

const headers = (...values) => ({ cookie: values.map((value) => ({ key: "Cookie", value })) });

test("parses every cookie header", () => {
  const cookies = parseCookies(headers("a=1; b=2", "c=3"));
  assert.deepEqual([...cookies], [["a", "1"], ["b", "2"], ["c", "3"]]);
});

test("trims spaces and keeps an equals sign inside a value", () => {
  const cookies = parseCookies(headers(" a = x=y ;b=2;; c"));
  assert.equal(cookies.get("a"), "x=y");
  assert.equal(cookies.get("b"), "2");
  assert.equal(cookies.has("c"), false);
});

test("keeps the first of two cookies with one name", () => {
  const cookies = parseCookies(headers("__Host-jaws-id=first", "__Host-jaws-id=second"));
  assert.equal(cookies.get("__Host-jaws-id"), "first");
});

test("reads no cookies from a request without a cookie header", () => {
  assert.equal(parseCookies({}).size, 0);
  assert.equal(parseCookies(undefined).size, 0);
});

test("treats names like __proto__ as plain names", () => {
  const cookies = parseCookies(headers("__proto__=x; constructor=y"));
  assert.equal(cookies.get("__proto__"), "x");
  assert.equal(cookies.get("constructor"), "y");
});

test("sets a host-only, secure, http-only, lax cookie on the whole site", () => {
  assert.equal(
    setCookie("__Host-jaws-id", "a.b.c", 43200),
    "__Host-jaws-id=a.b.c; Max-Age=43200; Path=/; Secure; HttpOnly; SameSite=Lax",
  );
});

test("clears a cookie with an empty value and Max-Age=0", () => {
  assert.equal(
    setCookie("__Host-jaws-signin", "", 0),
    "__Host-jaws-signin=; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax",
  );
});

test("never sets a Domain", () => {
  assert.doesNotMatch(setCookie("__Host-jaws-refresh", "r", 43200), /domain/i);
});

test("refuses a value that could break the header", () => {
  for (const value of ["a;b", "a b", "a\r\nSet-Cookie: x=y", 'a"b', "a,b", "a\\b", "é"]) {
    assert.throws(() => setCookie("__Host-jaws-id", value, 60), TypeError, JSON.stringify(value));
  }
});

test("refuses a bad name or Max-Age", () => {
  assert.throws(() => setCookie("a b", "v", 60), TypeError);
  assert.throws(() => setCookie("a=b", "v", 60), TypeError);
  assert.throws(() => setCookie("a", "v", -1), TypeError);
  assert.throws(() => setCookie("a", "v", 1.5), TypeError);
});

test("names neither the value nor the cookie in its error", () => {
  assert.throws(
    () => setCookie("__Host-jaws-id", "secret-token;", 60),
    (error) => !error.message.includes("secret-token"),
  );
});
