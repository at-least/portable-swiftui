#!/usr/bin/env bash
# Runs a command with the pinned Impeller found by SwiftPM:
#   scripts/with-impeller.sh swift build
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "with-impeller: no command given; write: scripts/with-impeller.sh swift build" >&2
  exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"${root}/scripts/fetch-impeller.sh" >&2
if [[ -f "${root}/.impeller/impeller.pc" ]]; then
  export PKG_CONFIG_PATH="${root}/.impeller"
  echo "with-impeller: PKG_CONFIG_PATH=${PKG_CONFIG_PATH}" >&2
fi
exec "$@"
