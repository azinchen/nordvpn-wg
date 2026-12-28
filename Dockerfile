# s6 overlay builder
FROM alpine:3.25.1 AS s6-builder

ARG TARGETARCH
ARG TARGETVARIANT

ENV PACKAGE="just-containers/s6-overlay"
ENV PACKAGEVERSION="3.2.3.2"

RUN echo "**** install security fix packages ****" && \
    echo "**** install mandatory packages ****" && \
    apk --no-cache --no-progress add \
        tar=1.35-r5 \
        xz=5.8.5-r0 \
        && \
    echo "**** create folders ****" && \
    mkdir -p /s6 && \
    echo "**** download ${PACKAGE} ****" && \
    echo "Target arch: ${TARGETARCH}${TARGETVARIANT}" && \
    # Map Docker TARGETARCH to s6-overlay architecture names
    case "${TARGETARCH}${TARGETVARIANT}" in \
        amd64)      s6_arch="x86_64" ;; \
        arm64)      s6_arch="aarch64" ;; \
        armv7)      s6_arch="arm" ;; \
        armv6)      s6_arch="armhf" ;; \
        386)        s6_arch="i686" ;; \
        ppc64le)    s6_arch="powerpc64le" ;; \
        riscv64)    s6_arch="riscv64" ;; \
        s390x)      s6_arch="s390x" ;; \
        *)          echo "Unsupported platform: ${TARGETARCH}${TARGETVARIANT}" >&2; exit 1 ;; \
    esac && \
    echo "Package ${PACKAGE} platform ${PACKAGEPLATFORM} version ${PACKAGEVERSION}" && \
    s6_url_base="https://github.com/${PACKAGE}/releases/download/v${PACKAGEVERSION}" && \
    wget -q "${s6_url_base}/s6-overlay-noarch.tar.xz" -qO /tmp/s6-overlay-noarch.tar.xz && \
    wget -q "${s6_url_base}/s6-overlay-${s6_arch}.tar.xz" -qO /tmp/s6-overlay-binaries.tar.xz && \
    wget -q "${s6_url_base}/s6-overlay-symlinks-noarch.tar.xz" -qO /tmp/s6-overlay-symlinks-noarch.tar.xz && \
    wget -q "${s6_url_base}/s6-overlay-symlinks-arch.tar.xz" -qO /tmp/s6-overlay-symlinks-arch.tar.xz && \
    tar -C /s6/ -Jxpf /tmp/s6-overlay-noarch.tar.xz && \
    tar -C /s6/ -Jxpf /tmp/s6-overlay-binaries.tar.xz && \
    tar -C /s6/ -Jxpf /tmp/s6-overlay-symlinks-noarch.tar.xz && \
    tar -C /s6/ -Jxpf /tmp/s6-overlay-symlinks-arch.tar.xz

# rootfs builder
FROM alpine:3.25.1 AS rootfs-builder

ARG IMAGE_VERSION=N/A \
    BUILD_DATE=N/A

RUN echo "**** install security fix packages ****" && \
    echo "**** install mandatory packages ****" && \
    apk --no-cache --no-progress add \
        jq=1.8.2-r0 \
        && \
    echo "**** end run statement ****"

COPY root/ /rootfs/
RUN chmod +x /rootfs/usr/local/bin/* || true && \
    chmod +x /rootfs/etc/s6-overlay/s6-rc.d/*/run  || true && \
    chmod +x /rootfs/etc/s6-overlay/s6-rc.d/*/finish || true && \
    chmod 644 /rootfs/usr/local/share/nordvpn/data/*.json && \
    for f in /rootfs/usr/local/share/nordvpn/data/*.json; do \
        jq -c . "$f" > "$f.tmp" && mv "$f.tmp" "$f"; \
    done && \
    safe_sed() { \
        local pattern="$1"; \
        local replacement="$2"; \
        local file="$3"; \
        local delim; \
        for delim in '/' '|' '#' '@' '%' '^' '&' '*' '+' '-' '_' '=' ':' ';' '<' '>' ',' '.' '?' '~'; do \
            if [ "${replacement%%*"$delim"*}" = "$replacement" ]; then \
                sed -i "s${delim}${pattern}${delim}${replacement}${delim}g" "$file"; \
                return; \
            fi; \
        done; \
        echo "No safe delimiter found for $pattern in $file"; \
    } && \
    safe_sed "__IMAGE_VERSION__" "${IMAGE_VERSION}" /rootfs/usr/local/bin/entrypoint && \
    safe_sed "__BUILD_DATE__" "${BUILD_DATE}" /rootfs/usr/local/bin/entrypoint
COPY --from=s6-builder /s6/ /rootfs/

# Main image
FROM alpine:3.25.1

ARG TARGETPLATFORM
ARG IMAGE_VERSION=N/A \
    BUILD_DATE=N/A

LABEL org.opencontainers.image.authors="Alexander Zinchenko <alexander@zinchenko.com>" \
      org.opencontainers.image.description="WireGuard client docker container that routes other containers' traffic through NordVPN servers automatically." \
      org.opencontainers.image.source="https://github.com/azinchen/nordvpn-wg" \
      org.opencontainers.image.licenses="AGPL-3.0" \
      org.opencontainers.image.title="NordVPN WireGuard Docker Container" \
      org.opencontainers.image.url="https://github.com/azinchen/nordvpn-wg" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}"

ENV S6_CMD_WAIT_FOR_SERVICES_MAXTIME=120000

RUN echo "**** install security fix packages ****" && \
    apk --no-cache --no-progress add \
        busybox=1.38.0-r13 \
        busybox-binsh=1.38.0-r13 \
        ssl_client=1.38.0-r13 \
        && \
    echo "**** install mandatory packages ****" && \
    echo "Target platform: ${TARGETPLATFORM}" && \
    apk --no-cache --no-progress add \
        curl=8.24.0-r0 \
        iptables=1.8.13-r0 \
        iptables-legacy=1.8.13-r0 \
        jq=1.8.2-r0 \
        wireguard-tools=1.0.20260223-r1 \
        wireguard-go=0.0.20250522-r11 \
        bind-tools=9.20.30-r1 \
        && \
    echo "**** keep wg and wg-quick out of /usr/bin ****" && \
    # Hosts with AppArmor profiles attached to /usr/bin/wg and /usr/bin/wg-quick
    # (Ubuntu ships them) apply those to an unconfined (privileged) container
    # too; they do not fit this image: wg-quick dies with "readlink: Permission
    # denied", wg cannot reach the wireguard-go socket. A profile attaches to
    # the path that is executed, so the tools live in /usr/local/bin.
    mv /usr/bin/wg /usr/bin/wg-quick /usr/local/bin/ && \
    echo "**** cleanup ****" && \
    rm -rf /tmp/* && \
    rm -rf /var/cache/apk/*

COPY --from=rootfs-builder /rootfs/ /

# Report container health from the VPN tunnel state: the probe checks wg0 and
# does a single short connectivity request. start-period covers initial tunnel
# bring-up; retries absorb transient blips and reconnects. Opt-in: the probe
# reports healthy unless HEALTHCHECK_ENABLED=true (or 1) is set.
HEALTHCHECK --interval=60s --timeout=15s --start-period=60s --retries=3 \
    CMD ["/usr/local/bin/vpn-healthcheck-probe"]

ENTRYPOINT ["/usr/local/bin/entrypoint"]
