#!/bin/sh

readonly ADDRESS_FIELD="content"
readonly API_BASE="https://developers.hostinger.com"

fetch_records() {
    zone_api
    require_http "fetch DNS records" 200
    case "$response_body" in
        '[]'|*'"name":'*) ;;
        *) reject_records ;;
    esac
    records_list=$(printf '%s' "$response_body" | sed 's/{"name":/\n{"name":/g')
}

zone_entry() {
    printf '{"name":"%s","records":[{"content":"%s"}],"ttl":%s,"type":"%s"}' "$1" "$2" "$4" "$3"
}

write_addresses() {
    _entries="$(zone_entry '@' "$public_ip" A "$RECORD_TTL"),$(zone_entry '*' "$public_ip" A "$RECORD_TTL"),$(zone_entry '@' "$public_ip6" AAAA "$RECORD_TTL"),$(zone_entry '*' "$public_ip6" AAAA "$RECORD_TTL")"
    zone_api_json PUT "{\"overwrite\":true,\"zone\":[${_entries}]}"
    require_http "write DNS records" 200 201
}

create_txt() {
    zone_api_json PUT "{\"overwrite\":false,\"zone\":[$(zone_entry "$record_name" "$record_value" TXT "$CHALLENGE_TTL")]}"
    require_http "create the TXT record" 200 201
}

delete_txt() {
    zone_api_json DELETE "{\"filters\":[{\"name\":\"${record_name}\",\"type\":\"TXT\"}]}"
}

if [ -r "$env_file" ]; then
    [ -n "$DNS_API" ] || DNS_API=$(env_value DNS_API "$env_file")
fi
require_var DNS_API "$DNS_API"

api_url="${API_BASE}/api/dns/v1/zones/${zone}"
api_headers="Authorization: Bearer ${DNS_API}"
