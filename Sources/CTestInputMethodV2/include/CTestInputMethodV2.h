#ifndef C_TEST_INPUT_METHOD_V2_H
#define C_TEST_INPUT_METHOD_V2_H

#if defined(__linux__)
/* memfd_create is a GNU extension, which glibc declares under this alone. */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <sys/mman.h>
#include <wayland-client.h>
#include "input-method-unstable-v2-client-protocol.h"

static inline const struct wl_interface *swift_test_wl_compositor_interface(void) { return &wl_compositor_interface; }
static inline const struct wl_interface *swift_test_wl_seat_interface(void) { return &wl_seat_interface; }
/* The input method's popup takes its buffer through wl_shm. */
static inline const struct wl_interface *swift_test_wl_shm_interface(void) { return &wl_shm_interface; }
static inline const struct wl_interface *swift_test_zwp_input_method_manager_v2_interface(void) { return &zwp_input_method_manager_v2_interface; }
/* Swift's Glibc gives no memfd_create; the popup's buffer is an anonymous file of memory. */
static inline int swift_test_memfd_create(const char *name) { return memfd_create(name, 0); }
#endif

#endif
