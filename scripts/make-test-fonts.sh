#!/usr/bin/env bash
# Rebuilds Sources/TestSupport/Fonts from pinned upstream fonts: the few characters the tests draw, so that a test never
# depends on a font of the machine. Run by hand when a test needs another character; the files it writes are committed.
# All four sources are under the SIL Open Font License 1.1 with no Reserved Font Name for "Noto".
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fonts="${root}/Sources/TestSupport/Fonts"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

notofonts='https://github.com/notofonts/notofonts.github.io/raw/e0ddd89f2ace818daaa29029b6f19374b8ce4d77/fonts'
cjk='https://github.com/notofonts/noto-cjk/raw/Sans2.004'
emoji='https://github.com/googlefonts/noto-emoji/raw/v2.047'

# subset <name of the file written> <address> <text whose characters are kept> [<more words for pyftsubset>]
subset() {
  local name="$1" address="$2" text="$3"
  shift 3
  echo "make-test-fonts: ${name} from ${address}"
  curl --fail --silent --show-error --location --max-time 300 --output "${work}/${name}" "${address}"
  uvx --from fonttools==4.60.1 pyftsubset "${work}/${name}" --text="${text}" --layout-features='*' --notdef-outline \
    --output-file="${fonts}/${name}" "$@"
}

latin="$(printf '%b' "$(printf '\\x%x' {32..126})")"
chinese='哈囉世界第二行你好中文輸入法測試字型粗細，。ㄋㄧㄏㄠˇˋˊ˙'

mkdir -p "${fonts}"
subset NotoSans-Regular.ttf "${notofonts}/NotoSans/hinted/ttf/NotoSans-Regular.ttf" "${latin}éñ→…" \
  --unicodes=U+0300-0304,U+0308
subset NotoSansHebrew-Regular.ttf "${notofonts}/NotoSansHebrew/hinted/ttf/NotoSansHebrew-Regular.ttf" 'שלום'
subset NotoSansTC-Regular.otf "${cjk}/Sans/SubsetOTF/TC/NotoSansTC-Regular.otf" "${chinese}"
subset NotoSansTC-Bold.otf "${cjk}/Sans/SubsetOTF/TC/NotoSansTC-Bold.otf" "${chinese}"
subset NotoColorEmoji.ttf "${emoji}/fonts/NotoColorEmoji.ttf" '👨‍👩‍👧‍👦😀'
curl --fail --silent --show-error --location --max-time 60 --output "${fonts}/OFL.txt" "${cjk}/LICENSE"
echo "make-test-fonts: wrote ${fonts}:"
ls -l "${fonts}"
