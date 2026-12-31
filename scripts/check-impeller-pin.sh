#!/usr/bin/env bash
# Compares the Impeller that one-gate.Dockerfile installs with the one that scripts/fetch-impeller.sh pins for linux-x64.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
release="$(sed -n "s/^release='\(.*\)'$/\1/p" scripts/fetch-impeller.sh)"
sha256="$(sed -n '/rid=linux-x64/{n;s/^ *wanted=//p;}' scripts/fetch-impeller.sh)"
if [[ -z "${release}" || -z "${sha256}" ]]; then
  echo "check-impeller-pin: scripts/fetch-impeller.sh has no line release='…' or no wanted=… after rid=linux-x64" >&2
  exit 1
fi
for wanted in "release=${release};" "${sha256}  /tmp/impeller.tar.gz"; do
  if ! grep -qF -- "${wanted}" one-gate.Dockerfile; then
    echo "check-impeller-pin: one-gate.Dockerfile does not hold \"${wanted}\", which scripts/fetch-impeller.sh pins" >&2
    exit 1
  fi
done
echo "check-impeller-pin: both pin ${release}, ${sha256}"
