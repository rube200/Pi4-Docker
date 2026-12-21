#!/bin/sh

readonly ACME_CHALLENGE_NAME="_acme-challenge"
readonly CHALLENGE_TTL=60
readonly DNS_RESOLVER="1.1.1.2"
readonly IPV4_LOOKUPS="https://api.ipify.org https://ifconfig.me https://icanhazip.com https://checkip.amazonaws.com"
readonly IPV4_REGEX='^([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$'
readonly IPV6_LOOKUPS="https://api6.ipify.org https://ipv6.icanhazip.com https://v6.ident.me https://ifconfig.me"
readonly IPV6_REGEX='^([0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}$'
readonly IPV6_WAIT_SECONDS=60
readonly NL='
'
readonly PROPAGATION_WAITS="5 10 30"
readonly PUBLIC_RESOLVERS="https://dns.google/resolve https://cloudflare-dns.com/dns-query"
readonly RECORD_TTL=3600

env_value() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | tail -n1 | tr -d "\"'\r" | sed 's/[[:space:]]*$//'
}

require_var() {
    if [ -z "$2" ]; then
        echo "Error: [dns] $1 is not set" >&2
        exit 1
    fi
}

lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

curl_direct() {
    _family=$1
    _url=$2
    shift 2
    _host=${_url#*://}
    _host=${_host%%/*}
    _host=${_host%%:*}
    if [ "$_family" = "6" ]; then
        _ip=$(dig +short "$_host" @"$DNS_RESOLVER" AAAA 2>/dev/null | grep -E '^[0-9a-fA-F:]+$' | head -n1)
        if [ -n "$_ip" ]; then
            _ip="[${_ip}]"
        fi
    else
        _ip=$(dig +short "$_host" @"$DNS_RESOLVER" A 2>/dev/null | grep -E '^[0-9.]+$' | head -n1)
    fi
    if [ -n "$_ip" ]; then
        curl "-${_family}" --resolve "${_host}:443:${_ip}" "$@" "$_url"
    else
        curl "-${_family}" "$@" "$_url"
    fi
}

zone_api() {
    _response=$(printf '%s\n' "$api_headers" \
        | curl_direct 4 "$api_url" \
            -s -w "\n%{http_code}" \
            --max-time 30 \
            -H @- \
            -H "Accept: application/json" \
            "$@") || true
    http_code=${_response##*"$NL"}
    response_body=${_response%"$NL"*}
}

zone_api_json() {
    zone_api -X "$1" -H "Content-Type: application/json" -d "$2"
}

require_http() {
    _action=$1
    shift
    for _code in "$@"; do
        if [ "$http_code" = "$_code" ]; then
            return 0
        fi
    done
    echo "Error: [dns] failed to ${_action} (HTTP ${http_code})" >&2
    echo "  Response: ${response_body}" >&2
    exit 1
}

reject_records() {
    echo "Error: [dns] the DNS provider did not return a record list" >&2
    echo "  Response: ${response_body}" >&2
    exit 1
}

fetch_public_ip() {
    _family=$1
    _needed=$2
    shift 2
    _answers=
    for _endpoint in "$@"; do
        _body=$(curl_direct "$_family" "$_endpoint" -sf --max-time 5) || continue
        _body=$(printf '%s' "$_body" | tr -d '[:space:]')
        [ -n "$_body" ] || continue
        _answers="${_answers}${_body}${NL}"
        if [ "$(printf '%s' "$_answers" | grep -cxF "$_body")" -ge "$_needed" ]; then
            printf '%s' "$_body"
            return 0
        fi
    done
    return 1
}

has_global_ip6() {
    ip -6 -o addr show scope global \
        | grep -v ' tentative' \
        | grep -q ' inet6 [23]'
}

wait_for_global_ip6() {
    if has_global_ip6; then
        return 0
    fi
    echo "[dns] Waiting up to ${IPV6_WAIT_SECONDS}s for a global IPv6 address..."
    _waited=0
    while ! has_global_ip6 && [ "$_waited" -lt "$IPV6_WAIT_SECONDS" ]; do
        sleep 5
        _waited=$((_waited + 5))
    done
}

stable_ip6() {
    _iface=$(ip -6 -o addr show to "$1" | awk '{print $2; exit}')
    ip -6 -o addr show dev "$_iface" scope global \
        | grep -v ' temporary' \
        | grep -v ' deprecated' \
        | grep ' inet6 [23]' \
        | awk '{print $4}' | cut -d/ -f1 | head -n1
}

find_public_ip() {
    echo "[dns] Getting public IPv4..."
    public_ip=$(fetch_public_ip 4 2 $IPV4_LOOKUPS) || true

    if ! printf '%s' "$public_ip" | grep -qE "$IPV4_REGEX"; then
        echo "Error: [dns] failed to get a public IPv4 that two services agree on" >&2
        exit 1
    fi
}

find_public_ip6() {
    wait_for_global_ip6

    echo "[dns] Getting public IPv6..."
    public_ip6=$(fetch_public_ip 6 1 $IPV6_LOOKUPS) || true

    if [ -n "$public_ip6" ] && ip -6 -o addr show to "$public_ip6" 2>/dev/null | grep -q ' temporary'; then
        echo "[dns] ${public_ip6} is a temporary address, using the stable one"
        public_ip6=$(stable_ip6 "$public_ip6")
    fi

    if ! printf '%s' "$public_ip6" | grep -qE "$IPV6_REGEX" || ! printf '%s' "$public_ip6" | grep -qE '^[23]'; then
        echo "Error: [dns] failed to get a global public IPv6" >&2
        exit 1
    fi

    if [ -z "$(ip -6 -o addr show to "$public_ip6" 2>/dev/null)" ]; then
        echo "Error: [dns] ${public_ip6} is not an address of this host, refusing to publish it" >&2
        exit 1
    fi
}

record_addresses() {
    printf '%s\n' "$records_list" \
        | grep -F "\"type\":\"$1\"" \
        | grep -F "\"name\":\"$2\"" \
        | grep -oE "\"${ADDRESS_FIELD}\":\"[0-9a-fA-F:.]+\"" \
        | cut -d'"' -f4
}

canonical_ip() {
    for _ip in $1; do
        getent ahosts "$_ip" | awk 'NR == 1 {print $1}'
    done
}

records_are_current() {
    for _name in "@" "*"; do
        _have=$(canonical_ip "$(record_addresses "$1" "$_name")")
        [ "$_have" = "$(canonical_ip "$2")" ] || return 1
    done
    return 0
}

report_change() {
    if records_are_current "$1" "$2"; then
        return 0
    fi
    _current=$(record_addresses "$1" "@" | head -n1)
    if [ -z "$_current" ]; then
        echo "[dns] Creating $1 record: $2"
    elif [ "$(canonical_ip "$_current")" = "$(canonical_ip "$2")" ]; then
        echo "[dns] Restoring $1 records: $2"
    else
        echo "[dns] Updating $1 record: ${_current} -> $2"
    fi
}

update_records() {
    find_public_ip
    find_public_ip6

    if [ -z "$(canonical_ip "$public_ip")" ] || [ -z "$(canonical_ip "$public_ip6")" ]; then
        echo "Error: [dns] getent failed to read the public addresses" >&2
        exit 1
    fi

    echo "[dns] Fetching DNS records..."
    fetch_records

    if records_are_current A "$public_ip" && records_are_current AAAA "$public_ip6"; then
        echo "[dns] A (${public_ip}) and AAAA (${public_ip6}) records are up to date"
        return 0
    fi

    report_change A "$public_ip"
    report_change AAAA "$public_ip6"
    write_addresses
    echo "[dns] A record set to ${public_ip}, AAAA record set to ${public_ip6}"
}

load_challenge() {
    require_var CERTBOT_DOMAIN "$CERTBOT_DOMAIN"
    require_var CERTBOT_VALIDATION "$CERTBOT_VALIDATION"

    _domain=$(lower "${CERTBOT_DOMAIN#\*.}")
    acme_fqdn="${ACME_CHALLENGE_NAME}.${_domain}"

    case "$_domain" in
        "$zone")
            record_name="$ACME_CHALLENGE_NAME"
            ;;
        *."$zone")
            record_name="${ACME_CHALLENGE_NAME}.${_domain%."$zone"}"
            ;;
        *)
            echo "Error: [dns] ${_domain} is not in the ${zone} zone" >&2
            exit 1
            ;;
    esac

    record_value=$(printf '%s' "$CERTBOT_VALIDATION" | sed 's/\\/\\\\/g; s/"/\\"/g')
}

nameservers_have_txt() {
    _nameservers=$(dig +short "$zone" @"$DNS_RESOLVER" NS 2>/dev/null | grep '\.$') || return 1
    for _nameserver in $_nameservers; do
        _ip=$(dig +short "$_nameserver" @"$DNS_RESOLVER" A 2>/dev/null | grep -E '^[0-9.]+$' | head -n1)
        [ -n "$_ip" ] || return 1
        dig +short +time=3 +tries=1 "$acme_fqdn" @"$_ip" TXT 2>/dev/null \
            | grep -qF -- "$CERTBOT_VALIDATION" || return 1
    done
    return 0
}

public_resolver_has_txt() {
    for _resolver in $PUBLIC_RESOLVERS; do
        _answer=$(curl_direct 4 "${_resolver}?name=${acme_fqdn}&type=TXT" \
            -sf --max-time 8 \
            -H "Accept: application/dns-json") || true
        if printf '%s' "$_answer" | grep -qF -- "$CERTBOT_VALIDATION"; then
            return 0
        fi
    done
    return 1
}

wait_for_txt() {
    echo "[dns] Waiting for the TXT record at ${acme_fqdn}..."
    _elapsed=0
    for _wait in $PROPAGATION_WAITS; do
        sleep "$_wait"
        _elapsed=$((_elapsed + _wait))
        if nameservers_have_txt || public_resolver_has_txt; then
            echo "[dns] TXT record visible after ${_elapsed}s"
            return 0
        fi
    done
    echo "Error: [dns] TXT record for ${acme_fqdn} not visible after ${_elapsed}s" >&2
    exit 1
}

create_challenge() {
    load_challenge
    echo "[dns] Creating TXT record for ${acme_fqdn}..."
    create_txt
    wait_for_txt
}

delete_challenge() {
    load_challenge
    echo "[dns] Deleting TXT record for ${acme_fqdn}..."
    delete_txt
    case "$http_code" in
        200|204)
            echo "[dns] TXT record deleted"
            ;;
        *)
            echo "Warning: [dns] cleanup returned HTTP ${http_code} (may be harmless if nothing to remove)" >&2
            echo "  Response: ${response_body}" >&2
            ;;
    esac
}
