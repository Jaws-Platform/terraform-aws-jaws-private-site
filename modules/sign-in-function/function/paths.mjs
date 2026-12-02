/**
 * Where a request goes after the sign-in check, and where a browser may be
 * sent back to.
 */

// Printable ASCII without the space. Browsers strip tabs and newlines from a
// URL, so `/\t/evil.example` would become `//evil.example`.
const PRINTABLE = /^[\x21-\x7e]*$/;
// A `.` or `..` path segment, plain or percent-encoded.
const DOT_SEGMENT = /(?:^|\/)(?:\.|%2e){1,2}(?:\/|$)/i;
// A backslash, plain or percent-encoded, which some servers read as `/`.
const BACKSLASH = /\\|%5c/i;

/**
 * `value` if it is a path on this site: it starts with exactly one `/`, and
 * holds no `\`, no control character, no space and nothing outside ASCII.
 * Anything else is `/`.
 *
 * @param {unknown} value
 * @returns {string}
 */
export function safeRedirectPath(value) {
  if (typeof value !== "string") return "/";
  if (!value.startsWith("/") || value.startsWith("//")) return "/";
  if (value.includes("\\") || !PRINTABLE.test(value)) return "/";
  return value;
}

/**
 * The granted folder of a mirror that `uri` falls under, if any:
 * `/files/<key>/<folder>…` for a folder in `config.mirrors[key]`. A path with
 * a dot segment or a backslash below the prefix is never a mirror path.
 *
 * @param {string} uri
 * @param {{ mirrors?: Record<string, string[]> }} config
 * @returns {{ folder: string, objectKey: string } | null}
 */
function grantedFolder(uri, config) {
  for (const [key, folders] of Object.entries(config.mirrors ?? {})) {
    const prefix = `/files/${key}/`;
    if (!uri.startsWith(prefix)) continue;
    const rest = uri.slice(prefix.length);
    if (DOT_SEGMENT.test(rest) || BACKSLASH.test(rest)) return null;
    const folder = folders.find((candidate) => rest.startsWith(candidate));
    if (folder !== undefined) return { folder, objectKey: rest };
  }
  return null;
}

/**
 * Rewrites a signed-in request for its origin:
 *
 * - a granted folder itself (`/files/<key>/<folder>`) becomes a listing of the
 *   mirror bucket's root, with only that folder as `prefix` and only the
 *   viewer's `continuation-token` carried over;
 * - anything else under a granted folder loses its `/files/<key>` prefix and
 *   its query, so the origin sees the mirror's own key;
 * - everything else gets static-site's index rewrite.
 *
 * @template {{ uri: string, querystring: string }} R
 * @param {R} request
 * @param {{ mirrors?: Record<string, string[]> }} config
 * @returns {R}
 */
export function rewrite(request, config) {
  const { uri } = request;
  const mirror = grantedFolder(uri, config);

  if (mirror !== null && mirror.objectKey === mirror.folder) {
    const token = new URLSearchParams(request.querystring).get("continuation-token");
    let querystring = `list-type=2&prefix=${encodeURIComponent(mirror.folder)}&delimiter=%2F`;
    if (token) querystring += `&continuation-token=${encodeURIComponent(token)}`;
    request.uri = "/";
    request.querystring = querystring;
  } else if (mirror !== null) {
    request.uri = `/${mirror.objectKey}`;
    request.querystring = "";
  } else if (uri.endsWith("/")) {
    request.uri = `${uri}index.html`;
  } else if (!uri.includes(".")) {
    request.uri = `${uri}/index.html`;
  }
  return request;
}
