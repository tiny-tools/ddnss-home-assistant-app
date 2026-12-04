#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# dehydrated hook of the ddnss.de app (DNS-01 challenge).
#
# The service exports what the hook needs:
#   DDNSS_UPDATE_KEY   update key of the account
#   DDNSS_TXT_URL      upd.php endpoint for the TXT requests (ip4. or ip6.)
#   DDNSS_TXT_IP6      optional IPv6 address sent as ip6= with the TXT requests
#                      (IPv6 only: sets the AAAA record instead of the A record)
#   DDNSS_CERTFILE     file name in /ssl for the full chain
#   DDNSS_KEYFILE      file name in /ssl for the private key
#
# ddnss.de semantics this hook relies on:
#   - txtm=1&txt=<value> replaces all TXT records of the host with the value and
#     also publishes it at _acme-challenge.<host>; txtm=2 deletes all of them.
#     A host holds one challenge value at a time, so dehydrated runs with
#     --separate-challenges (deploy, validate, next).
#   - txtm=1 also sets the address of the sending address family, just like an
#     IP update (txtm=2 leaves it alone). Sending the requests to the endpoint
#     the IP updates use keeps the address the same one the updater sets.
# ==============================================================================
set -o nounset -o pipefail

# shellcheck source=SCRIPTDIR/common.sh
source /usr/lib/ddnss/common.sh

SSL_DIR="${DDNSS_SSL_DIR:-/ssl}"
# How long to wait until every authoritative nameserver serves the value.
PROPAGATION_TIMEOUT="${DDNSS_PROPAGATION_TIMEOUT:-180}"
ip6_param=()
if [[ "${DDNSS_TXT_IP6:-}" =~ ^[0-9a-f:]+$ ]]; then
    ip6_param=("ip6=${DDNSS_TXT_IP6}")
fi

# The ddnss.de host that carries the challenge of a certificate name.
challenge_host() {
    local name="${1,,}"
    name="${name#\*.}"
    echo "${name%.}"
}

# Authoritative nameservers of the zone a host lives in. DDNSS_NAMESERVERS is an
# undocumented override for the local tests ("none" skips the check).
nameservers() {
    local host="${1}" zone ns
    if [[ -n "${DDNSS_NAMESERVERS:-}" ]]; then
        [[ "${DDNSS_NAMESERVERS}" == "none" ]] || echo "${DDNSS_NAMESERVERS}"
        return
    fi
    zone="${host#*.}"
    ns="$(dig +short +time=3 +tries=2 NS "${zone}" 2> /dev/null | sed 's/\.$//' | sort -u | tr '\n' ' ')"
    if [[ -z "${ns// /}" ]]; then
        ns="ns1.ddnss.de ns2.ddnss.de ns3.ddnss.de"
    fi
    echo "${ns}"
}

# Wait until all authoritative nameservers answer with the challenge value.
# Let's Encrypt validates from several places, so one server is not enough.
wait_for_propagation() {
    local host="${1}" value="${2}" deadline ns answer
    local -a servers pending
    read -r -a servers <<< "$(nameservers "${host}")"
    if ((${#servers[@]} == 0)); then
        return 0
    fi
    deadline=$(($(date +%s) + PROPAGATION_TIMEOUT))
    while true; do
        pending=()
        for ns in "${servers[@]}"; do
            answer="$(dig +short +norecurse +time=3 +tries=1 TXT "_acme-challenge.${host}" "@${ns}" 2> /dev/null || true)"
            if [[ "${answer}" != *"\"${value}\""* ]]; then
                pending+=("${ns}")
            fi
        done
        if ((${#pending[@]} == 0)); then
            ddnss::log info "TXT record of ${host} is live on ${servers[*]}"
            return 0
        fi
        if (($(date +%s) >= deadline)); then
            ddnss::log warning "TXT record of ${host} not yet visible on ${pending[*]} after ${PROPAGATION_TIMEOUT} s, trying anyway"
            return 0
        fi
        sleep 5
    done
}

deploy_challenge() {
    local name="${1}" token_value="${3}" host
    host="$(challenge_host "${name}")"
    ddnss::log info "Setting the DNS-01 challenge for ${name} on ${host}"
    if ! ddnss::request "${DDNSS_TXT_URL}" "${DDNSS_UPDATE_KEY}" "${host}" "txtm=1" "txt=${token_value}" "${ip6_param[@]}"; then
        ddnss::log error "Could not set the TXT record of ${host}: $(ddnss::describe)"
        return 1
    fi
    wait_for_propagation "${host}" "${token_value}"
}

clean_challenge() {
    local name="${1}" host
    host="$(challenge_host "${name}")"
    ddnss::log info "Removing the TXT records of ${host}"
    if ! ddnss::request "${DDNSS_TXT_URL}" "${DDNSS_UPDATE_KEY}" "${host}" "txtm=2" "${ip6_param[@]}"; then
        # Not fatal: the next certificate run replaces the value again.
        ddnss::log warning "Could not remove the TXT records of ${host}: $(ddnss::describe)"
    fi
}

deploy_cert() {
    local keyfile="${2}" fullchainfile="${4}"
    if ! cp -f "${fullchainfile}" "${SSL_DIR}/${DDNSS_CERTFILE}" || ! cp -f "${keyfile}" "${SSL_DIR}/${DDNSS_KEYFILE}"; then
        ddnss::log error "Could not copy the certificate to ${SSL_DIR}/${DDNSS_CERTFILE} and ${SSL_DIR}/${DDNSS_KEYFILE}; check certfile, keyfile and the free space in ${SSL_DIR}"
        return 1
    fi
    ddnss::log info "New certificate saved as ${SSL_DIR}/${DDNSS_CERTFILE} and ${SSL_DIR}/${DDNSS_KEYFILE}"
}

invalid_challenge() {
    local name="${1}"
    ddnss::log error "Let's Encrypt could not validate ${name}"
}

request_failure() {
    local status="${1}" reason="${2}"
    ddnss::log error "Let's Encrypt request failed (HTTP ${status}): ${reason}"
}

handler="${1:-}"
if [[ "${handler}" =~ ^(deploy_challenge|clean_challenge|deploy_cert|invalid_challenge|request_failure)$ ]]; then
    shift
    "${handler}" "$@"
fi
