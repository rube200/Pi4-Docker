FROM alpine:3.25.1

ARG DOH_PROXY_VERSION=0.11.2
ARG DOH_PROXY_SHA256_AARCH64=e7447392bd8cf0cbab47c9adfb82eacddceff8dbfc79ff59679276128799d6c5
ARG DOH_PROXY_SHA256_X86_64=4d3fc088d1fe8038d0c1a1ea01ed251dec6681f7a5fbb44e0a405e41dd6ab1c6

RUN apk upgrade --no-cache \
    && apk add --no-cache curl tzdata

RUN --mount=type=bind,source=install-doh-proxy.sh,target=/install-doh-proxy.sh \
    sh /install-doh-proxy.sh

COPY --chmod=755 docker-entrypoint.sh healthcheck.sh /usr/local/bin/

EXPOSE 3000/tcp

USER nobody

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
