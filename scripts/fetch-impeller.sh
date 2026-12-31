#!/usr/bin/env bash
# Puts the pinned Impeller binary into .impeller/<rid>/ and writes impeller.pc into <folder> (.impeller where none is
# given), by which SwiftPM finds it where PKG_CONFIG_PATH names that folder: scripts/with-impeller.sh sets it, and
# one-gate.json does for its build and its steps. A program linked so records the library's absolute path and needs no
# LD_LIBRARY_PATH as it starts; SwiftPM refuses an -rpath from a .pc file.
# Where an impeller is installed on the system (one-gate.Dockerfile, which pins the same release), nothing is fetched.
#   scripts/fetch-impeller.sh [<folder>]
set -euo pipefail

release='3.50.2-7ba05ddf9b-p44bab604'
base="https://github.com/shinyorg/impeller-natives/releases/download/${release}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
store="${root}/.impeller"
folder="${1:-${store}}"

if installed="$(env -u PKG_CONFIG_PATH pkg-config --variable=libdir impeller 2>/dev/null)"; then
  echo "fetch-impeller: the system's own impeller in ${installed} is used; nothing fetched"
  exit 0
fi

system="$(uname -s)"
processor="$(uname -m)"
case "${system}" in
  Linux) platform=linux ;;
  # Git Bash, MSYS2 and Cygwin, the shells that run this script on Windows.
  MINGW* | MSYS* | CYGWIN*) platform=windows ;;
  *)
    echo "fetch-impeller: no pinned Impeller for ${system}; add its rid and SHA256 to scripts/fetch-impeller.sh" >&2
    exit 1
    ;;
esac
case "${platform}-${processor}" in
  linux-x86_64)
    rid=linux-x64
    wanted=bacf9a052e47c74fcade8e0c90fe8b2c5e77ab9011ad4d34831fc9aea2d2e31a
    ;;
  linux-aarch64)
    rid=linux-arm64
    wanted=3541134958326809e1ecce4bcd99e7da90f2be46b901ddd3d32a898e67796eea
    ;;
  windows-x86_64)
    rid=win-x64
    wanted=3f997497e02521a6b674582120fcd7cf3b89bd7609cb146f10e00e32f456223b
    ;;
  windows-aarch64)
    rid=win-arm64
    wanted=cdd3e278840370ed8734137b112daf028081467f1f155f5509f0b43d2f5a1c63
    ;;
  *)
    echo "fetch-impeller: no pinned Impeller for ${platform}-${processor}; add its rid and SHA256 to scripts/fetch-impeller.sh" >&2
    exit 1
    ;;
esac

# What the archive holds below lib/: Linux names the library as a libtool one, Windows as impeller.dll.
case "${rid}" in
  linux-*) library='libimpeller.*' ;;
  win-*) library='impeller.dll' ;;
  *)
    echo "fetch-impeller: no library name is known for ${rid}" >&2
    exit 1
    ;;
esac

# The archive's own SHA256 in the folder says which archive was unpacked there, so a new pin replaces an old folder.
stamp="${store}/${rid}/archive.sha256"
if [[ -f "${stamp}" && "$(<"${stamp}")" == "${wanted}" ]]; then
  echo "fetch-impeller: ${release} for ${rid} is already in ${store}/${rid}; nothing fetched"
else
  mkdir -p "${store}"
  work="$(mktemp -d "${store}/fetch.XXXXXX")"
  trap 'rm -rf "${work}"' EXIT
  address="${base}/impeller-${release}-${rid}.tar.gz"
  echo "fetch-impeller: fetching ${address}"
  curl --fail --silent --show-error --location --max-time 300 --output "${work}/archive.tar.gz" "${address}"
  found="$(sha256sum "${work}/archive.tar.gz")"
  found="${found%% *}"
  if [[ "${found}" != "${wanted}" ]]; then
    echo "fetch-impeller: ${address} has SHA256 ${found}, wanted ${wanted}; the archive is refused." >&2
    echo "fetch-impeller: compare both with SHA256SUMS of that release before changing the pin." >&2
    exit 1
  fi
  mkdir "${work}/${rid}"
  tar -xzf "${work}/archive.tar.gz" -C "${work}/${rid}" --strip-components=1
  if [[ ! -f "${work}/${rid}/include/impeller.h" ]] || ! ls "${work}/${rid}/lib/${library}" >/dev/null; then
    echo "fetch-impeller: ${address} holds no include/impeller.h or no lib/${library} below its one top folder" >&2
    exit 1
  fi
  echo "${wanted}" >"${work}/${rid}/archive.sha256"
  rm -rf "${store:?}/${rid}"
  mv "${work}/${rid}" "${store}/${rid}"
  echo "fetch-impeller: unpacked ${release} for ${rid} into ${store}/${rid} (SHA256 ${wanted})"
fi

libdir="${store}/${rid}/lib"
if [[ "${rid}" == linux-* ]]; then
  # A program records the SONAME of what it is linked with, and the library's is a bare name. So it is linked with a stub
  # of the same functions, all empty, whose SONAME is the library's absolute path: the stub is never loaded, and the
  # library stays as its SHA256 was checked. Made each time, as the path is another once the checkout has moved.
  libdir="${store}/${rid}/stub"
  mkdir -p "${libdir}"
  functions="$(nm -D --defined-only "${store}/${rid}/lib/libimpeller.so" | awk '$2 == "T" && $3 ~ /^Impeller/ { print $3 }')"
  if [[ -z "${functions}" ]]; then
    echo "fetch-impeller: ${store}/${rid}/lib/libimpeller.so exports no function named Impeller…" >&2
    exit 1
  fi
  stub="$(mktemp "${libdir}/stub.XXXXXX")"
  awk '{ print ".globl " $1 "\n.type " $1 ", %function\n" $1 ":" }' <<<"${functions}" |
    clang -shared -nostdlib -x assembler - -o "${stub}" -Wl,-soname,"${store}/${rid}/lib/libimpeller.so"
  mv "${stub}" "${libdir}/libimpeller.so"
fi

# The absolute path, so that the build's flags are the same whichever folder the file is read from.
mkdir -p "${folder}"
cat >"${folder}/impeller.pc" <<PC
prefix=${store}/${rid}
libdir=${libdir}
includedir=\${prefix}/include

Name: impeller
Description: Flutter's standalone Impeller renderer
Version: ${release%%-*}
Cflags: -I\${includedir}
Libs: -L\${libdir} -limpeller
PC
echo "fetch-impeller: wrote ${folder}/impeller.pc"
