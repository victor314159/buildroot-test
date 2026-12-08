FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# Dépendances host requises par Buildroot (cf. manuel, "System requirements")
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential bash bc binutils bzip2 ca-certificates cpio diffutils \
        file findutils git gzip libncurses-dev make patch perl python3 rsync \
        sed tar unzip wget xz-utils util-linux procps \
    && rm -rf /var/lib/apt/lists/*

# Buildroot ne doit pas tourner en root (host-tar & co refusent)
ARG UID=1000
ARG GID=1000
RUN (getent group "$GID" >/dev/null || groupadd -g "$GID" builder) \
    && useradd -m -u "$UID" -g "$GID" -s /bin/bash builder \
    && mkdir -p /build /out \
    && chown "$UID:$GID" /build /out

COPY --chmod=755 bench.sh /usr/local/bin/bench.sh

ARG BR_VERSION=2026.02.3
ARG DEFCONFIG=freescale_imx8mpevk_defconfig
ENV BR_VERSION=${BR_VERSION} \
    DEFCONFIG=${DEFCONFIG}

USER builder
WORKDIR /build
ENTRYPOINT ["/usr/local/bin/bench.sh"]
