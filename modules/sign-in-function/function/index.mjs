/**
 * The Lambda@Edge entry point (`index.handler`). Lambda@Edge has no
 * environment variables, so the site's settings come from the config.json
 * that Terraform renders into the package beside this file.
 */
import { readFileSync } from "node:fs";

import { createHandler } from "./handler.mjs";

const config = JSON.parse(readFileSync(new URL("./config.json", import.meta.url), "utf8"));

export const handler = createHandler({
  config,
  fetch,
  now: () => Math.floor(Date.now() / 1000),
  log: (entry) => console.log(JSON.stringify(entry)),
});
