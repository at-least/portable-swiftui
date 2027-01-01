#!/usr/bin/env bash
# Puts the pinned Impeller binary into .impeller/<rid>/ and writes impeller.pc into <folder> (.impeller where none is
# given), by which SwiftPM finds it where PKG_CONFIG_PATH names that folder: scripts/with-impeller.sh sets it, and
# one-gate.json does for its build and its steps. A program linked so records the library's absolute path and needs no
# LD_LIBRARY_PATH as it starts; SwiftPM refuses an -rpath from a .pc file.
# Where an impeller is installed on the system (one-gate.Dockerfile, which pins the same release), nothing is fetched.
#   scripts/fetch-impeller.sh [<folder>]
set -euo pipefail

release='3.50.2-7ba05ddf9b-p2bf5f6db'
base="https://github.com/at-least/impeller-natives/releases/download/${release}"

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
    wanted=2a378be55d292acf5df791b8d26e44fe28158817a2d8be0a6c42619b2bfa421e
    ;;
  linux-aarch64)
    rid=linux-arm64
    wanted=5053464c43605c8ef6e312d2dbc1ad79763d1906eb2e0de97f23c8be4a97648c
    ;;
  windows-x86_64)
    rid=win-x64
    wanted=0206ce54fb738c8ce49831ccf62f21fde49c8ab92a3cf0b94d4e67240e15eb29
    ;;
  windows-aarch64)
    rid=win-arm64
    wanted=e2bf7aa5fe03c0e4c3259842ce0cbae2f9a57897f033e45c002a27355511b296
    ;;
  *)
    echo "fetch-impeller: no pinned Impeller for ${platform}-${processor}; add its rid and SHA256 to scripts/fetch-impeller.sh" >&2
    exit 1
    ;;
esac

# What the archive holds below lib/: Linux's library is libimpeller.so, Windows's impeller.dll.
case "${rid}" in
  linux-*) library='libimpeller.so' ;;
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
  if [[ ! -f "${work}/${rid}/include/impeller.h" || ! -f "${work}/${rid}/lib/${library}" ]]; then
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
elif [[ "${rid}" == win-* ]]; then
  case "${rid}" in
    win-x64)
      machine='i386:x86-64'
      msvc_machine='X64'
      ;;
    win-arm64)
      machine='arm64'
      msvc_machine='ARM64'
      ;;
    *)
      echo "fetch-impeller: no dlltool machine name is known for ${rid}" >&2
      exit 1
      ;;
  esac
  dll="${store}/${rid}/lib/impeller.dll"
  bundled_import_lib="${store}/${rid}/lib/impeller.dll.lib"
  def="${store}/${rid}/lib/impeller.def"
  import_lib="${store}/${rid}/lib/impeller.lib"
  if [[ -f "${bundled_import_lib}" ]]; then
    cp -f "${bundled_import_lib}" "${import_lib}"
  elif command -v llvm-readobj >/dev/null 2>&1; then
    functions="$(llvm-readobj --coff-exports "${dll}" | awk '/^[[:space:]]*Name:[[:space:]]*Impeller/ { print $2 }')"
  elif command -v python3 >/dev/null 2>&1; then
    functions="$(python3 - "${dll}" <<'PY'
import struct, sys

with open(sys.argv[1], "rb") as f:
    data = f.read()
if data[:2] != b"MZ":
    raise SystemExit("not a PE file")
pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
if data[pe_offset:pe_offset + 4] != b"PE\0\0":
    raise SystemExit("invalid PE signature")
num_sections = struct.unpack_from("<H", data, pe_offset + 6)[0]
opt_size = struct.unpack_from("<H", data, pe_offset + 20)[0]
opt_offset = pe_offset + 24
magic = struct.unpack_from("<H", data, opt_offset)[0]
if magic == 0x20B:  # PE32+
    export_rva, export_size = struct.unpack_from("<II", data, opt_offset + 112)
elif magic == 0x10B:  # PE32
    export_rva, export_size = struct.unpack_from("<II", data, opt_offset + 96)
else:
    raise SystemExit(f"unknown PE optional header magic 0x{magic:x}")
if export_rva == 0 or export_size == 0:
    raise SystemExit("no export directory")
sections_offset = opt_offset + opt_size
sections = []
for i in range(num_sections):
    off = sections_offset + i * 40
    vsize, vaddr, rsize, raddr = struct.unpack_from("<IIII", data, off + 8)
    sections.append((vaddr, max(vsize, rsize), raddr))

def rva_to_off(rva):
    for vaddr, span, raddr in sections:
        if vaddr <= rva < vaddr + span:
            return raddr + (rva - vaddr)
    raise SystemExit(f"RVA 0x{rva:x} not mapped in any section")

exp_off = rva_to_off(export_rva)
num_names = struct.unpack_from("<I", data, exp_off + 24)[0]
names_rva = struct.unpack_from("<I", data, exp_off + 32)[0]
names_off = rva_to_off(names_rva)
for i in range(num_names):
    name_rva = struct.unpack_from("<I", data, names_off + i * 4)[0]
    name_off = rva_to_off(name_rva)
    end = data.index(b"\0", name_off)
    name = data[name_off:end].decode("ascii", errors="strict")
    if name.startswith("Impeller"):
        print(name)
PY
    )"
  else
    echo "fetch-impeller: neither llvm-readobj nor python3 is available to read exports from ${dll}" >&2
    exit 1
  fi
  if [[ ! -f "${bundled_import_lib}" ]]; then
    if [[ -z "${functions}" ]]; then
      echo "fetch-impeller: ${dll} exports no function named Impeller…" >&2
      exit 1
    fi
    {
      echo "LIBRARY impeller.dll"
      echo "EXPORTS"
      awk '{ print "  " $1 }' <<<"${functions}"
    } >"${def}"
    if command -v llvm-dlltool >/dev/null 2>&1; then
      llvm-dlltool -m "${machine}" -d "${def}" -l "${import_lib}"
    elif command -v lib.exe >/dev/null 2>&1; then
      def_arg="${def}"
      lib_arg="${import_lib}"
      if command -v cygpath >/dev/null 2>&1; then
        def_arg="$(cygpath -w "${def}")"
        lib_arg="$(cygpath -w "${import_lib}")"
      fi
      lib.exe "/def:${def_arg}" "/out:${lib_arg}" "/machine:${msvc_machine}"
    else
      echo "fetch-impeller: neither llvm-dlltool nor lib.exe is available to generate ${import_lib}" >&2
      exit 1
    fi
  fi
fi

# The absolute path, so that the build's flags are the same whichever folder the file is read from.
pc_prefix="${store}/${rid}"
pc_libdir="${libdir}"
if [[ "${rid}" == win-* ]]; then
  if command -v cygpath >/dev/null 2>&1; then
    pc_prefix="$(cygpath -m "${pc_prefix}")"
    pc_libdir="$(cygpath -m "${pc_libdir}")"
  else
    pc_prefix="${pc_prefix//\\//}"
    pc_libdir="${pc_libdir//\\//}"
  fi
fi
mkdir -p "${folder}"
if [[ "${rid}" == win-* ]]; then
  # SwiftPM's Windows .pc parser treats ':' in drive-letter variable definitions as a syntax error, so emit direct flags.
  cat >"${folder}/impeller.pc" <<PC
Name: impeller
Description: Flutter's standalone Impeller renderer
Version: ${release%%-*}
Cflags: -I${pc_prefix}/include
Libs: -L${pc_libdir} -limpeller
PC
else
  cat >"${folder}/impeller.pc" <<PC
prefix=${pc_prefix}
libdir=${pc_libdir}
includedir=\${prefix}/include

Name: impeller
Description: Flutter's standalone Impeller renderer
Version: ${release%%-*}
Cflags: -I\${includedir}
Libs: -L\${libdir} -limpeller
PC
fi
echo "fetch-impeller: wrote ${folder}/impeller.pc"
