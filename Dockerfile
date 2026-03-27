# ══════════════════════════════════════════════════════════
# AI Dev Sandbox — Golden Image Dockerfile
# THIS FILE IS THE SOURCE OF TRUTH.
# If it's not built here, it doesn't exist in the image.
# ══════════════════════════════════════════════════════════

FROM ubuntu:24.04 AS base

# ── Copy manifest and scripts first (cache-friendly ordering) ──
COPY image-manifest.yml /build/image-manifest.yml
COPY scripts/ /build/scripts/
COPY config/ /build/config/
RUN chmod +x /build/scripts/*.sh

# ══════════════════════════════════════════════════════════
# STAGE 1: System foundation
# Rarely changes. Cached most of the time.
# ══════════════════════════════════════════════════════════
FROM base AS system
RUN /build/scripts/01-system-base.sh

# ══════════════════════════════════════════════════════════
# STAGE 2: Security hardening
# Changes only when CIS benchmark rules are updated.
# ══════════════════════════════════════════════════════════
FROM system AS hardened
RUN /build/scripts/02-hardening.sh
RUN /build/scripts/02b-motd.sh

# ══════════════════════════════════════════════════════════
# STAGE 3: User setup
# Changes rarely (shell config, directories).
# ══════════════════════════════════════════════════════════
FROM hardened AS user-setup
RUN /build/scripts/03-user-setup.sh

# ══════════════════════════════════════════════════════════
# STAGE 4: Language runtimes
# Changes when image-manifest.yml language versions change.
# This is the most expensive layer (~5-10 min).
# ══════════════════════════════════════════════════════════
FROM user-setup AS languages
RUN /build/scripts/04-languages.sh

# ══════════════════════════════════════════════════════════
# STAGE 5: AI tools
# Changes frequently (these tools update daily/weekly).
# Intentionally late in the build so earlier layers are cached.
# ══════════════════════════════════════════════════════════
FROM languages AS ai-tools
RUN /build/scripts/05-ai-tools.sh

# ══════════════════════════════════════════════════════════
# STAGE 6: Dev tools + linters + LSPs + DB clients
# Changes when tools are added/updated.
# ══════════════════════════════════════════════════════════
FROM ai-tools AS dev-tools
RUN /build/scripts/06-dev-tools.sh
RUN /build/scripts/07-db-clients.sh
RUN /build/scripts/08-lsp-servers.sh

# ══════════════════════════════════════════════════════════
# STAGE 7: Finalize
# Lock down, clean up, write metadata.
# ══════════════════════════════════════════════════════════
FROM dev-tools AS final
RUN /build/scripts/09-finalize.sh

# ── Write build metadata into the image ──
ARG BUILD_DATE
ARG IMAGE_VERSION
RUN echo "{\"version\":\"${IMAGE_VERSION:-dev}\",\"built_at\":\"${BUILD_DATE:-unknown}\",\"base\":\"ubuntu-24.04\"}" \
    > /etc/aidev-image.json

# ── Clean up build directory ──
RUN rm -rf /build

# ── Default: start SSH (for local testing) ──
EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]