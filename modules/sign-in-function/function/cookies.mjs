/**
 * Reading the viewer's cookies and writing the function's own.
 *
 * Every cookie the function sets is `__Host-` prefixed: `Secure`, `Path=/`
 * and no `Domain`, so only this site's own host can set or read it. Errors
 * never name the value, which may be a token.
 */

// RFC 7230 token: what a cookie name may hold.
const NAME = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
// RFC 6265 cookie-octet: no controls, spaces, quotes, commas, semicolons or backslashes.
const VALUE = /^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]*$/;

/**
 * The cookies a viewer sent, from every `cookie` header. When a name appears
 * twice, the first value wins.
 *
 * @param {Record<string, Array<{ key?: string, value: string }>> | undefined} headers
 * @returns {Map<string, string>}
 */
export function parseCookies(headers) {
  const cookies = new Map();
  for (const entry of headers?.cookie ?? []) {
    for (const pair of String(entry?.value ?? "").split(";")) {
      const separator = pair.indexOf("=");
      if (separator < 0) continue;
      const name = pair.slice(0, separator).trim();
      if (name !== "" && !cookies.has(name)) cookies.set(name, pair.slice(separator + 1).trim());
    }
  }
  return cookies;
}

/**
 * A `Set-Cookie` value: host-only, `HttpOnly`, `Secure`, `SameSite=Lax`, on
 * the whole site. An empty value with `maxAge` 0 clears the cookie.
 *
 * @param {string} name
 * @param {string} value
 * @param {number} maxAge seconds
 * @returns {string}
 */
export function setCookie(name, value, maxAge) {
  if (typeof name !== "string" || !NAME.test(name)) throw new TypeError("invalid cookie name");
  if (typeof value !== "string" || !VALUE.test(value)) throw new TypeError("invalid cookie value");
  if (!Number.isInteger(maxAge) || maxAge < 0) throw new TypeError("invalid cookie Max-Age");
  return `${name}=${value}; Max-Age=${maxAge}; Path=/; Secure; HttpOnly; SameSite=Lax`;
}
