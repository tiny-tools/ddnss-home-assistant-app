# https://contributors.home-assistant.io/apps/guides/dockerfile/
# The Supervisor no longer passes BUILD_FROM, so the default is the base image.
# Same pinned base image as the Duck DNS app (Alpine 3.24, docker-base 2026.11.1).
ARG BUILD_FROM=ghcr.io/home-assistant/base:3.24-2026.11.1@sha256:5021aac8a4b7f2a1397e23a9749dfe9f736463ffa471df6b200216c68d530fe6
FROM ${BUILD_FROM}

# dehydrated from the Xebozone fork (as in the Duck DNS app): it adds
# --separate-challenges, which ddnss.de needs because a host holds one TXT
# value at a time. The download is pinned by its SHA-256.
ARG DEHYDRATED_VERSION=0.8.0
ARG DEHYDRATED_SHA256=2f87271ef3d7f5e9f998e96c5c2e8985466f550c1b9f1dcab6f10ce5eddc1237
RUN apk add --no-cache bind-tools openssl \
    && curl -sSLf -o /usr/bin/dehydrated \
        "https://raw.githubusercontent.com/Xebozone/dehydrated/${DEHYDRATED_VERSION}/dehydrated" \
    && echo "${DEHYDRATED_SHA256}  /usr/bin/dehydrated" | sha256sum -c - \
    && chmod a+x /usr/bin/dehydrated

COPY rootfs /

ARG BUILD_VERSION=dev
ENV DDNSS_APP_VERSION=${BUILD_VERSION}

LABEL \
    io.hass.type="app" \
    org.opencontainers.image.title="Home Assistant App: ddnss.de" \
    org.opencontainers.image.description="Free dynamic DNS from ddnss.de with Let's Encrypt certificates" \
    org.opencontainers.image.source="https://github.com/nova-digital-group/ddnss-home-assistant-apps"
