#!/usr/bin/env bash
# Generates Sources/CWaylandProtocols/ deterministically from /usr/share/wayland-protocols, and from scripts/protocols/
# for what that package does not ship, using wayland-scanner.
# Usage:
#   scripts/generate-wayland-protocols.sh           # regenerate into Sources/CWaylandProtocols/
#   scripts/generate-wayland-protocols.sh --check   # verify committed files match the installed protocol XMLs
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
protocol_dir="${WAYLAND_PROTOCOLS_DIR:-/usr/share/wayland-protocols}"
mode="generate"

if [[ $# -eq 1 && "$1" == "--check" ]]; then
  mode="check"
elif [[ $# -ne 0 ]]; then
  echo "generate-wayland-protocols: unknown arguments $*; usage: $0 [--check]" >&2
  exit 2
fi

if ! command -v wayland-scanner >/dev/null 2>&1; then
  echo "generate-wayland-protocols: wayland-scanner not found; install libwayland-dev" >&2
  exit 1
fi

if [[ ! -d "${protocol_dir}" ]]; then
  echo "generate-wayland-protocols: ${protocol_dir} not found; install wayland-protocols" >&2
  exit 1
fi

# Order matters: tablet-v2 must precede cursor-shape-v1 because cursor-shape-v1 references zwp_tablet_tool_v2, and
# xdg-shell must precede wlr-layer-shell-unstable-v1, which references xdg_popup. A path that starts with scripts/ is
# in this repository; every other one is under ${protocol_dir}.
protocols=(
  "stable/xdg-shell/xdg-shell.xml:xdg-shell"
  "unstable/xdg-decoration/xdg-decoration-unstable-v1.xml:xdg-decoration-unstable-v1"
  "staging/fractional-scale/fractional-scale-v1.xml:fractional-scale-v1"
  "stable/viewporter/viewporter.xml:viewporter"
  "stable/tablet/tablet-v2.xml:tablet-v2"
  "staging/cursor-shape/cursor-shape-v1.xml:cursor-shape-v1"
  "unstable/text-input/text-input-unstable-v3.xml:text-input-unstable-v3"
  "staging/ext-session-lock/ext-session-lock-v1.xml:ext-session-lock-v1"
  "scripts/protocols/wlr-layer-shell-unstable-v1.xml:wlr-layer-shell-unstable-v1"
)

generate_into() {
  local dest="$1"
  rm -rf "${dest}"
  mkdir -p "${dest}/include"

  local umbrella="${dest}/include/CWaylandProtocols.h"
  {
    echo "#ifndef C_WAYLAND_PROTOCOLS_H"
    echo "#define C_WAYLAND_PROTOCOLS_H"
    echo ""
    echo "#if defined(__linux__)"
    echo "#include <wayland-client.h>"
  } >"${umbrella}"

  for entry in "${protocols[@]}"; do
    local rel="${entry%%:*}"
    local name="${entry##*:}"
    local xml="${protocol_dir}/${rel}"
    if [[ "${rel}" == scripts/* ]]; then
      xml="${root}/${rel}"
    fi
    if [[ ! -f "${xml}" ]]; then
      echo "generate-wayland-protocols: missing protocol XML ${xml}" >&2
      exit 1
    fi

    local header="${dest}/include/${name}-client-protocol.h"
    local source="${dest}/${name}-protocol.c"

    {
      echo "#if defined(__linux__)"
      wayland-scanner client-header "${xml}" /dev/stdout |
        sed -E '/^ \* @section page_iface_/d'
      echo "#endif"
    } >"${header}"

    {
      echo "#if defined(__linux__)"
      wayland-scanner public-code "${xml}" /dev/stdout | cat
      echo "#else"
      echo "typedef int portable_swiftui_wayland_protocols_${name//-/_}_unused;"
      echo "#endif"
    } >"${source}"

    echo "#include \"${name}-client-protocol.h\"" >>"${umbrella}"
  done

  {
    echo ""
    echo "static inline const struct wl_interface *swift_wl_compositor_interface(void) { return &wl_compositor_interface; }"
    echo "static inline const struct wl_interface *swift_wl_output_interface(void) { return &wl_output_interface; }"
    echo "static inline const struct wl_interface *swift_wl_seat_interface(void) { return &wl_seat_interface; }"
    echo "static inline const struct wl_interface *swift_wl_data_device_manager_interface(void) { return &wl_data_device_manager_interface; }"
    echo "static inline const struct wl_interface *swift_xdg_wm_base_interface(void) { return &xdg_wm_base_interface; }"
    echo "static inline const struct wl_interface *swift_zxdg_decoration_manager_v1_interface(void) { return &zxdg_decoration_manager_v1_interface; }"
    echo "static inline const struct wl_interface *swift_wp_fractional_scale_manager_v1_interface(void) { return &wp_fractional_scale_manager_v1_interface; }"
    echo "static inline const struct wl_interface *swift_wp_viewporter_interface(void) { return &wp_viewporter_interface; }"
    echo "static inline const struct wl_interface *swift_wp_cursor_shape_manager_v1_interface(void) { return &wp_cursor_shape_manager_v1_interface; }"
    echo "static inline const struct wl_interface *swift_zwp_text_input_manager_v3_interface(void) { return &zwp_text_input_manager_v3_interface; }"
    echo "static inline const struct wl_interface *swift_ext_session_lock_manager_v1_interface(void) { return &ext_session_lock_manager_v1_interface; }"
    echo "static inline const struct wl_interface *swift_zwlr_layer_shell_v1_interface(void) { return &zwlr_layer_shell_v1_interface; }"
    echo "#endif"
    echo ""
    echo "#endif"
  } >>"${umbrella}"
}

if [[ "${mode}" == "generate" ]]; then
  generate_into "${root}/Sources/CWaylandProtocols"
  echo "generate-wayland-protocols: wrote ${#protocols[@]} protocols into Sources/CWaylandProtocols"
else
  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp}"' EXIT
  generate_into "${tmp}/CWaylandProtocols"
  if ! diff -ru "${root}/Sources/CWaylandProtocols" "${tmp}/CWaylandProtocols"; then
    echo "generate-wayland-protocols: Sources/CWaylandProtocols is out of date; run scripts/generate-wayland-protocols.sh" >&2
    exit 1
  fi
  echo "generate-wayland-protocols: Sources/CWaylandProtocols matches its protocol XMLs (${#protocols[@]} protocols)"
fi
