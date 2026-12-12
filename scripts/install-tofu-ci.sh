#!/usr/bin/env bash
# Pinned V2 toolchain for the Linux x86-64 GitHub-hosted runners.
set -euo pipefail
cd "${RUNNER_TEMP:?}"
curl --fail --location --retry 3 --output tofu.zip https://github.com/opentofu/opentofu/releases/download/v1.13.11/tofu_1.13.11_linux_amd64.zip
echo '3bbd03884e96daa05e11c94ae3d785ba4506d945993c636868eb9b847e3298ba  tofu.zip' | sha256sum --check
unzip -q tofu.zip tofu
echo "$RUNNER_TEMP" >> "$GITHUB_PATH"
