#!/usr/bin/env bash
set -euo pipefail
test -n "${RUNNER_TEMP:-}" && test -n "${GITHUB_PATH:-}"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
url=https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz
curl --fail --silent --show-error --retry 3 "$url" -o "$temp/flutter.tar.xz"
(
  cd "$temp"
  echo '4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678  flutter.tar.xz' |
    sha256sum -c
)
tar -xJf "$temp/flutter.tar.xz" -C "$RUNNER_TEMP"
echo "$RUNNER_TEMP/flutter/bin" >> "$GITHUB_PATH"
