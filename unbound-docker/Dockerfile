FROM alpine:3.25.1

RUN apk upgrade --no-cache \
    && apk add --no-cache bind-tools ca-certificates-bundle tzdata unbound

COPY --chmod=644 pi-hole.conf /etc/unbound/unbound.conf.d/pi-hole.conf
COPY --chmod=755 healthcheck.sh /usr/local/bin/

EXPOSE 5335/tcp 5335/udp

CMD ["unbound", "-d", "-d"]
