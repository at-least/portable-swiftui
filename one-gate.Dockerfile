# Linux whole-gate container for portable-swiftui: Debian 13 (trixie) with Swift, native Wayland, xkbcommon, Fontconfig,
# Vulkan, Mesa's software Vulkan driver lavapipe, headless weston and labwc, Noto's fonts, and the pinned Impeller below
# /usr/local.
FROM swift:6.4.3-trixie
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends \
    ca-certificates curl fonts-noto-cjk fonts-noto-color-emoji git libfontconfig-dev libvulkan-dev \
    labwc libwayland-dev libxkbcommon-dev mesa-vulkan-drivers pkg-config python3 wayland-protocols weston \
    && rm -rf /var/lib/apt/lists/*
# The release and the SHA256 of linux-x64 in scripts/fetch-impeller.sh, which fetches nothing where it finds this one: a
# new pin is written in both.
RUN set -eu; release=3.50.2-7ba05ddf9b-p3993ccf3; \
    curl --fail --silent --show-error --location --max-time 300 --output /tmp/impeller.tar.gz \
    "https://github.com/at-least/impeller-natives/releases/download/${release}/impeller-${release}-linux-x64.tar.gz"; \
    echo "804dff88fbc69a34786524e7c0ce7a1769c82f1e2aa8e0f50ef2a61d1c9681a4  /tmp/impeller.tar.gz" | sha256sum -c -; \
    mkdir /tmp/impeller; tar -xzf /tmp/impeller.tar.gz -C /tmp/impeller --strip-components=1; \
    install -D -m 755 /tmp/impeller/lib/libimpeller.so /usr/local/lib/libimpeller.so; \
    install -D -m 644 /tmp/impeller/include/impeller.h /usr/local/include/impeller.h; \
    mkdir -p /usr/local/lib/pkgconfig; \
    printf '%s\n' 'prefix=/usr/local' 'libdir=${prefix}/lib' 'includedir=${prefix}/include' '' 'Name: impeller' \
    'Description: Flutter standalone Impeller renderer' "Version: ${release%%-*}" 'Cflags: -I${includedir}' \
    'Libs: -L${libdir} -limpeller' > /usr/local/lib/pkgconfig/impeller.pc; \
    ldconfig; rm -r /tmp/impeller /tmp/impeller.tar.gz
