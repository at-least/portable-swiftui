#!/usr/bin/env bash
# Compares the Impeller that one-gate.Dockerfile installs with the one that scripts/fetch-impeller.sh pins for linux-x64,
# and holds that every pin of the script, Linux's and Windows's, is a SHA256 of 64 hex digits.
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
# Each rid with the SHA256 on the line after it.
pins="$(awk '/^ *rid=/ { rid=$0; sub(/^ *rid=/, "", rid); next } /^ *wanted=/ && rid != "" { print rid " " $0; rid="" }' scripts/fetch-impeller.sh)"
rids="$(awk '{ print $1 }' <<<"${pins}")"
for rid in linux-x64 linux-arm64 win-x64 win-arm64; do
  if ! grep -qx "${rid}" <<<"${rids}"; then
    echo "check-impeller-pin: scripts/fetch-impeller.sh pins no ${rid}; add its rid and SHA256" >&2
    exit 1
  fi
done
while read -r rid pin; do
  if [[ ! "${pin}" =~ ^wanted=[0-9a-f]{64}$ ]]; then
    echo "check-impeller-pin: scripts/fetch-impeller.sh pins ${rid} as \"${pin}\", which is not wanted=<64 hex digits>" >&2
    exit 1
  fi
done <<<"${pins}"
count="$(wc -l <<<"${pins}")"
echo "check-impeller-pin: one-gate.Dockerfile and scripts/fetch-impeller.sh both pin ${release}, linux-x64 ${sha256}; ${count} pins well-formed"
