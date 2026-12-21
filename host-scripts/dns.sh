#!/bin/sh
set -e

MODE=$1

case "$MODE" in
    update|auth|cleanup) ;;
    *)
        echo "Error: [dns] invalid usage" >&2
        echo "  Usage: $0 update|auth|cleanup" >&2
        exit 1
        ;;
esac

scripts_dir="$(dirname "$(readlink -f "$0")")"

. "${scripts_dir}/dns-lib.sh"

env_file="$(dirname "$(dirname "$(readlink -f "$0")")")/.env"
if [ -e "$env_file" ] && [ ! -r "$env_file" ]; then
    echo "Error: [dns] cannot read ${env_file}" >&2
    exit 1
fi
if [ -r "$env_file" ]; then
    [ -n "$DNS_PROVIDER" ] || DNS_PROVIDER=$(env_value DNS_PROVIDER "$env_file")
    [ -n "$HOST_SERVER_HOSTNAME" ] || HOST_SERVER_HOSTNAME=$(env_value HOST_SERVER_HOSTNAME "$env_file")
fi

if [ -z "$DNS_PROVIDER" ] && [ "$MODE" = "update" ]; then
    echo "Note: [dns] DNS_PROVIDER is not set, skipping the DNS record update" >&2
    exit 0
fi

provider=$(lower "$DNS_PROVIDER")

case "$provider" in
    hostinger|spaceship) ;;
    *)
        echo "Error: [dns] DNS_PROVIDER must be hostinger or spaceship, not '${DNS_PROVIDER}'" >&2
        exit 1
        ;;
esac

require_var HOST_SERVER_HOSTNAME "$HOST_SERVER_HOSTNAME"

if ! command -v curl >/dev/null 2>&1; then
    echo "Error: [dns] curl is not installed" >&2
    exit 1
fi

if ! command -v dig >/dev/null 2>&1; then
    echo "Warning: [dns] dig is not installed; using the system resolver, which may not be up yet at boot" >&2
fi

zone=$(lower "$HOST_SERVER_HOSTNAME")

. "${scripts_dir}/dns-${provider}.sh"

case "$MODE" in
    update) update_records ;;
    auth) create_challenge ;;
    cleanup) delete_challenge ;;
esac
