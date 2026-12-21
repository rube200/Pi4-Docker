#!/bin/sh

readonly ADDRESS_FIELD="address"
readonly API_BASE="https://spaceship.dev/api/v1"

fetch_records() {
    zone_api -G -d "take=500" -d "skip=0"
    require_http "fetch DNS records" 200
    _body=$(printf '%s' "$response_body" | tr -d '[:space:]')
    case "$_body" in
        *'"items":['*) ;;
        *) reject_records ;;
    esac
    records_list=$(printf '%s' "$_body" \
        | sed 's/"group":{[^}]*}//g' \
        | tr '{' '\n')
}

address_item() {
    printf '{"type":"%s","name":"%s","address":"%s","ttl":%s}' "$1" "$2" "$3" "$RECORD_TTL"
}

stale_items() {
    for _name in "@" "*"; do
        for _address in $(record_addresses "$1" "$_name"); do
            [ "$(canonical_ip "$_address")" = "$(canonical_ip "$2")" ] \
                || printf ',{"type":"%s","name":"%s","address":"%s"}' "$1" "$_name" "$_address"
        done
    done
}

write_addresses() {
    _items="$(address_item A '@' "$public_ip"),$(address_item A '*' "$public_ip"),$(address_item AAAA '@' "$public_ip6"),$(address_item AAAA '*' "$public_ip6")"
    zone_api_json PUT "{\"force\":true,\"items\":[${_items}]}"
    require_http "write DNS records" 204

    fetch_records
    _stale="$(stale_items A "$public_ip")$(stale_items AAAA "$public_ip6")"
    if [ -n "$_stale" ]; then
        echo "[dns] Deleting outdated records..."
        zone_api_json DELETE "[${_stale#,}]"
        require_http "delete outdated DNS records" 204
    fi
}

txt_item() {
    printf '{"type":"TXT","name":"%s","value":"%s","ttl":%s}' "$record_name" "$1" "$CHALLENGE_TTL"
}

txt_values() {
    printf '%s\n' "$records_list" \
        | grep -F '"type":"TXT"' \
        | grep -F "\"name\":\"${record_name}\"" \
        | sed -n 's/.*"value":"\([^"]*\)".*/\1/p'
}

create_txt() {
    fetch_records
    _items=$(txt_item "$record_value")
    for _value in $(txt_values); do
        if [ "$_value" != "$record_value" ]; then
            _items="${_items},$(txt_item "$_value")"
        fi
    done
    zone_api_json PUT "{\"items\":[${_items}]}"
    require_http "create the TXT record" 204
}

delete_txt() {
    zone_api_json DELETE "[{\"type\":\"TXT\",\"name\":\"${record_name}\",\"value\":\"${record_value}\"}]"
}

if [ -r "$env_file" ]; then
    [ -n "$DNS_API_KEY" ] || DNS_API_KEY=$(env_value DNS_API_KEY "$env_file")
    [ -n "$DNS_API_SECRET" ] || DNS_API_SECRET=$(env_value DNS_API_SECRET "$env_file")
fi
require_var DNS_API_KEY "$DNS_API_KEY"
require_var DNS_API_SECRET "$DNS_API_SECRET"

api_url="${API_BASE}/dns/records/${zone}"
api_headers="X-API-Key: ${DNS_API_KEY}${NL}X-API-Secret: ${DNS_API_SECRET}"
