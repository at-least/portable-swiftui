# Linux whole-gate container for swift-one-ui: Debian 13 (trixie) with Swift 6.4.3, SDL3, Fontconfig, Vulkan,
# Mesa lavapipe software Vulkan driver, and Noto CJK fonts.
FROM swift:6.4.3-trixie
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends \
    ca-certificates curl fonts-noto-cjk git libfontconfig-dev libsdl3-dev libvulkan-dev \
    mesa-vulkan-drivers pkg-config \
    && rm -rf /var/lib/apt/lists/*
