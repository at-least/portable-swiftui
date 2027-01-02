#ifndef C_WAYLAND_PROTOCOLS_H
#define C_WAYLAND_PROTOCOLS_H

#if defined(__linux__)
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"
#include "xdg-decoration-unstable-v1-client-protocol.h"
#include "fractional-scale-v1-client-protocol.h"
#include "viewporter-client-protocol.h"
#include "tablet-v2-client-protocol.h"
#include "cursor-shape-v1-client-protocol.h"
#include "text-input-unstable-v3-client-protocol.h"
#include "ext-session-lock-v1-client-protocol.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

static inline const struct wl_interface *swift_wl_compositor_interface(void) { return &wl_compositor_interface; }
static inline const struct wl_interface *swift_wl_output_interface(void) { return &wl_output_interface; }
static inline const struct wl_interface *swift_wl_seat_interface(void) { return &wl_seat_interface; }
static inline const struct wl_interface *swift_wl_data_device_manager_interface(void) { return &wl_data_device_manager_interface; }
static inline const struct wl_interface *swift_xdg_wm_base_interface(void) { return &xdg_wm_base_interface; }
static inline const struct wl_interface *swift_zxdg_decoration_manager_v1_interface(void) { return &zxdg_decoration_manager_v1_interface; }
static inline const struct wl_interface *swift_wp_fractional_scale_manager_v1_interface(void) { return &wp_fractional_scale_manager_v1_interface; }
static inline const struct wl_interface *swift_wp_viewporter_interface(void) { return &wp_viewporter_interface; }
static inline const struct wl_interface *swift_wp_cursor_shape_manager_v1_interface(void) { return &wp_cursor_shape_manager_v1_interface; }
static inline const struct wl_interface *swift_zwp_text_input_manager_v3_interface(void) { return &zwp_text_input_manager_v3_interface; }
static inline const struct wl_interface *swift_ext_session_lock_manager_v1_interface(void) { return &ext_session_lock_manager_v1_interface; }
static inline const struct wl_interface *swift_zwlr_layer_shell_v1_interface(void) { return &zwlr_layer_shell_v1_interface; }
#endif

#endif
