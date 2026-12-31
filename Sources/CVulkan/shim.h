#if defined(__linux__)
#define VK_USE_PLATFORM_WAYLAND_KHR 1
#elif defined(_WIN32)
#define VK_USE_PLATFORM_WIN32_KHR 1
#endif
#include <vulkan/vulkan.h>
