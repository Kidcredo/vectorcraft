# syntax=docker/dockerfile:1
# Community-maintained self-hosting recipe (see packaging/web/README.md#docker).
ARG RUST_VERSION=1.99
ARG CADDY_VERSION=2.10-alpine

FROM rust:${RUST_VERSION}-slim-bookworm AS builder
ARG TRUNK_VERSION=0.21.14

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/* \
    && rustup target add wasm32-unknown-unknown

RUN set -eu; \
    case "$(uname -m)" in \
        x86_64) arch=x86_64 ;; \
        aarch64) arch=aarch64 ;; \
        *) echo 'The web builder supports amd64 and arm64' >&2; exit 1 ;; \
    esac; \
    asset="trunk-${arch}-unknown-linux-musl.tar.gz"; \
    url="https://github.com/trunk-rs/trunk/releases/download/v${TRUNK_VERSION}"; \
    cd /tmp; \
    curl -fsSL --retry 3 -A Vectorcraft-dev "$url/$asset" -o "$asset"; \
    curl -fsSL --retry 3 -A Vectorcraft-dev "$url/$asset.sha256" -o "$asset.sha256"; \
    printf '%s  %s\n' "$(cat "$asset.sha256")" "$asset" | sha256sum -c -; \
    tar -xzf "$asset" -C /usr/local/bin trunk; \
    rm "$asset" "$asset.sha256"; \
    trunk --version

# Optional full web-font support (e.g. Arabic and CJK).
ARG CRAFT_FONTS=true
ARG CRAFT_FONTS_REPO=https://github.com/storytold/craft-fonts.git
ARG CRAFT_FONTS_REF=3d9ab3a132ed0eff457e424226a435a901da30d3
RUN set -eu; \
    if [ "${CRAFT_FONTS}" = "true" ]; then \
        git clone --depth 1 "${CRAFT_FONTS_REPO}" /craft-fonts \
        && cd /craft-fonts && git fetch --depth 1 origin "${CRAFT_FONTS_REF}" && git checkout "${CRAFT_FONTS_REF}"; \
    fi

WORKDIR /src
COPY . .
WORKDIR /src/apps/vectorcraft-web

ARG CARGO_PROFILE_WASM_RELEASE_LTO=thin
ARG CARGO_BUILD_JOBS=1
ARG VECTORCRAFT_BUILD_SHA=
ARG VECTORCRAFT_BUILD_DATE=

RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target \
    --mount=type=cache,target=/root/.cache/trunk \
    set -eu; \
    if [ "${CRAFT_FONTS}" = "true" ]; then export CRAFT_FONTS_DIR=/craft-fonts; fi; \
    trunk build --release --locked \
    && test -s /src/dist/web/index.html \
    && gzip -9 -k /src/dist/web/*.wasm /src/dist/web/*.js /src/dist/web/index.html

FROM caddy:${CADDY_VERSION} AS runtime
WORKDIR /srv
COPY Caddyfile /etc/caddy/Caddyfile
COPY --from=builder /src/dist/web/ /srv/
COPY LICENSE-MIT LICENSE-APACHE NOTICE ASSETS.md /srv/

# Run without root privileges. Caddy's config/data directories are redirected to /tmp.
RUN addgroup -S -g 10001 vectorcraft \
    && adduser -S -D -H -u 10001 -G vectorcraft vectorcraft \
    && mkdir -p /tmp/caddy/config /tmp/caddy/data \
    && chown -R 10001:10001 /tmp/caddy
ENV XDG_CONFIG_HOME=/tmp/caddy/config \
    XDG_DATA_HOME=/tmp/caddy/data
USER 10001:10001

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
ENTRYPOINT ["caddy"]
CMD ["run", "--config", "/etc/caddy/Caddyfile", "--adapter", "caddyfile"]
