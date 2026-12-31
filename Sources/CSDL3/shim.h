#include <SDL3/SDL.h>
#include <SDL3/SDL_metal.h>
#include <SDL3/SDL_vulkan.h>

// Swift does not import SDL's flag macros, as each holds a cast.
static const SDL_WindowFlags kSDLWindowVulkan = SDL_WINDOW_VULKAN;
static const SDL_WindowFlags kSDLWindowMetal = SDL_WINDOW_METAL;
static const SDL_WindowFlags kSDLWindowResizable = SDL_WINDOW_RESIZABLE;
static const SDL_WindowFlags kSDLWindowHighPixelDensity = SDL_WINDOW_HIGH_PIXEL_DENSITY;
static const SDL_InitFlags kSDLInitVideo = SDL_INIT_VIDEO;
