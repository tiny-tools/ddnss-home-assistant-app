#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# Shared helpers of the ddnss.de app: one throttled request to upd.php and the
# parsing of its answer. Sourced by the service (run) and the dehydrated hook.
#
# upd.php answers (byte-for-byte like the legacy ddnss.de system):
#   - HTTP 200, header "DDNSS-Response: good", body "Updated N hostname."
#     ("hostnames" for N > 1, also when the address did not change). N counts
#     the hosts that were found.
#   - HTTP 200 with "- badauth :", "- notfqdn :", "- nohost :" or "- badysys :"
#     lines in the body; DDNSS-Response carries the last error except nohost.
#   - HTTP 200 with "- disabled :" and DDNSS-Response: disabled: the account is suspended
#   - HTTP 200 with "- ucount :" and no DDNSS-Response: the daily update limit
#     of at least one requested host is reached; the other hosts of the request
#     are updated all the same.
#   - HTTP 503 "Sie wurden für kurze Zeit gesperrt, grund: flooding": too many
#     requests from this address.
#
# The update key never appears in a log line, an error message or argv.
# ==============================================================================

# upd.php on ip4.<domain> only answers over IPv4 and sets the A record from the
# sender address; ip6.<domain> does the same for IPv6 and the AAAA record.
# The domain is ddnss.de, or with the app option api_domain "host" the domain
# of the host names (ddnss::api_domain_of_host). Only the fixed domains below
# are possible, so the update key can never be sent to another server.
# DDNSS_URL_IPV4 and DDNSS_URL_IPV6 are undocumented overrides for the local
# tests (tests/run-tests.sh), are not app options and win over api_domain.
readonly DDNSS_API_DOMAINS="ddnss.de ddnss-production.de ddnss-staging.de"

# API domain of a host name: the test domain of the new system it lies under,
# at any depth (x.ddnss-staging.de, x.dyn.ddnss-staging.de); every other zone
# (ddnss.de, dyn.ddnss.de, ddnss.ch, home-webserver.de, …) is served by the
# API of ddnss.de.
#   $1 = host name (lower case, "*." and a trailing dot allowed)
ddnss::api_domain_of_host() {
    local host="${1#\*.}" domain
    host="${host%.}"
    for domain in ${DDNSS_API_DOMAINS}; do
        [[ "${domain}" != "ddnss.de" && "${host}" == *".${domain}" ]] && {
            echo "${domain}"
            return 0
        }
    done
    echo "ddnss.de"
}
DDNSS_URL_IPV4_OVERRIDE="${DDNSS_URL_IPV4:-}"
DDNSS_URL_IPV6_OVERRIDE="${DDNSS_URL_IPV6:-}"

# Select the API domain and derive the upd.php URLs from it.
#   $1 = domain (empty means ddnss.de)
# Returns 1 and changes nothing for a domain outside DDNSS_API_DOMAINS.
ddnss::use_api_domain() {
    local domain="${1:-ddnss.de}"
    case " ${DDNSS_API_DOMAINS} " in
        *" ${domain} "*) ;;
        *) return 1 ;;
    esac
    DDNSS_API_DOMAIN="${domain}"
    DDNSS_URL_IPV4="${DDNSS_URL_IPV4_OVERRIDE:-https://ip4.${domain}/upd.php}"
    DDNSS_URL_IPV6="${DDNSS_URL_IPV6_OVERRIDE:-https://ip6.${domain}/upd.php}"
    export DDNSS_API_DOMAIN DDNSS_URL_IPV4 DDNSS_URL_IPV6
}

# The service exports DDNSS_API_DOMAIN for the dehydrated hook; anything else
# falls back to ddnss.de.
ddnss::use_api_domain "${DDNSS_API_DOMAIN:-}" || ddnss::use_api_domain ddnss.de

# ddnss.de blocks a client address after more than 6 requests in 20 seconds
# (per endpoint). Keeping at least 5 seconds between two requests of this app
# stays well below that, also while a certificate is requested.
DDNSS_MIN_GAP="${DDNSS_MIN_GAP:-5}"
DDNSS_STATE_FILE="${DDNSS_STATE_FILE:-/tmp/ddnss-last-request}"

# Results of the last ddnss::request call.
DDNSS_RESULT=""   # good | partial | badauth | notfqdn | nohost | badsys | ucount | disabled | blocked | http | unknown | connection
DDNSS_UPDATED=""  # N of "Updated N hostname."
DDNSS_HTTP=""     # HTTP status code

ddnss::log() {
    # $1 = level (debug|info|warning|error), rest = message.
    local level="${1}"
    shift
    if declare -F "bashio::log.${level}" > /dev/null; then
        "bashio::log.${level}" "$@"
    else
        echo "[${level}] $*" >&2
    fi
}

# Wait until at least DDNSS_MIN_GAP seconds have passed since the last request.
ddnss::throttle() {
    local last now wait
    last="$(cat "${DDNSS_STATE_FILE}" 2> /dev/null || echo 0)"
    [[ "${last}" =~ ^[0-9]+$ ]] || last=0
    now="$(date +%s)"
    # Timestamps have whole seconds, so one more second guarantees the gap.
    wait=$((last + DDNSS_MIN_GAP + 1 - now))
    if ((wait > 0)); then
        sleep "${wait}"
    fi
    date +%s > "${DDNSS_STATE_FILE}"
}

# Number of names in a comma-separated host list ("all" counts as unknown).
ddnss::count_hosts() {
    local IFS=','
    local -a parts
    read -r -a parts <<< "${1}"
    echo "${#parts[@]}"
}

# Send one request to upd.php.
#   $1 = endpoint URL (DDNSS_URL_IPV4 or DDNSS_URL_IPV6)
#   $2 = update key
#   $3 = host list ("all" or comma-separated FQDNs)
#   $4... = further query parameters as name=value (sent URL-encoded)
# Sets DDNSS_RESULT, DDNSS_UPDATED and DDNSS_HTTP. Returns 0 only for "good".
ddnss::request() {
    local url="${1}" key="${2}" hosts="${3}"
    shift 3
    local -a args=()
    local param body_file header_file status header errors requested

    for param in "$@"; do
        args+=(--data-urlencode "${param}")
    done

    body_file="$(mktemp)"
    header_file="$(mktemp)"
    DDNSS_RESULT=""
    DDNSS_UPDATED=""
    DDNSS_HTTP=""

    ddnss::throttle
    # The key goes through a curl config read from stdin, so it is not visible
    # in the process list. Keys only contain letters and digits; anything else
    # is stripped before it gets here.
    if ! status="$(printf 'data-urlencode = "key=%s"\n' "${key}" |
        curl --silent --show-error --max-time 20 --get --config - \
            --user-agent "ddnss-home-assistant-app/${DDNSS_APP_VERSION:-dev}" \
            --data-urlencode "host=${hosts}" "${args[@]}" \
            --dump-header "${header_file}" --output "${body_file}" \
            --write-out '%{http_code}' "${url}" 2>&1)"; then
        # curl errors name the host but never the query string.
        DDNSS_RESULT="connection"
        DDNSS_HTTP="${status##*$'\n'}"
        ddnss::log debug "curl: ${status%%$'\n'*}"
        rm -f "${body_file}" "${header_file}"
        return 1
    fi
    DDNSS_HTTP="${status}"

    header="$(grep -i '^DDNSS-Response:' "${header_file}" | tail -n 1 | cut -d: -f2- | tr -d ' \r' | tr '[:upper:]' '[:lower:]' || true)"
    errors="$(grep -oE -- '- (badauth|notfqdn|nohost|badysys|ucount|disabled) :' "${body_file}" | awk '{print $2}' | sort -u | tr '\n' ' ' || true)"
    DDNSS_UPDATED="$(grep -oE 'Updated [0-9]+ hostname' "${body_file}" | head -n 1 | awk '{print $2}' || true)"
    rm -f "${body_file}" "${header_file}"

    if [[ "${status}" == "503" ]]; then
        DDNSS_RESULT="blocked"
    elif [[ "${status}" != "200" ]]; then
        DDNSS_RESULT="http"
    elif [[ " ${errors}" == *" ucount "* ]]; then
        DDNSS_RESULT="ucount"
    elif [[ " ${errors}" == *" disabled "* || "${header}" == "disabled" ]]; then
        DDNSS_RESULT="disabled"
    elif [[ " ${errors}" == *" badauth "* || "${header}" == "badauth" ]]; then
        DDNSS_RESULT="badauth"
    elif [[ " ${errors}" == *" notfqdn "* || "${header}" == "notfqdn" ]]; then
        DDNSS_RESULT="notfqdn"
    elif [[ " ${errors}" == *" nohost "* ]]; then
        DDNSS_RESULT="nohost"
    elif [[ " ${errors}" == *" badysys "* || "${header}" == "badsys" ]]; then
        DDNSS_RESULT="badsys"
    elif [[ "${header}" == "good" && -n "${DDNSS_UPDATED}" ]]; then
        DDNSS_RESULT="good"
        if [[ "${hosts}" != "all" ]]; then
            requested="$(ddnss::count_hosts "${hosts}")"
            if ((DDNSS_UPDATED < requested)); then
                DDNSS_RESULT="partial"
            fi
        fi
    else
        DDNSS_RESULT="unknown"
    fi

    [[ "${DDNSS_RESULT}" == "good" ]]
}

# One human-readable sentence for the result of the last request.
ddnss::describe() {
    case "${DDNSS_RESULT}" in
        good) echo "updated ${DDNSS_UPDATED} host(s)" ;;
        partial) echo "only ${DDNSS_UPDATED} of the requested hosts were updated; check that all host names exist in your account and that the update key covers them" ;;
        badauth) echo "the update key was rejected (badauth)" ;;
        notfqdn) echo "a host name is missing or invalid (notfqdn)" ;;
        nohost) echo "none of the hosts can be updated with this update key; check that each host name exists in the account of the key and that the key is allowed for it (nohost)" ;;
        badsys) echo "the request was rejected (badysys)" ;;
        ucount) echo "ddnss.de refused the request: the daily update limit of a host is reached (ucount)" ;;
        disabled) echo "ddnss.de refused the request: the account is suspended (disabled)" ;;
        blocked) echo "ddnss.de refused the request (HTTP 503: too many requests from this address)" ;;
        http) echo "unexpected HTTP status ${DDNSS_HTTP}" ;;
        connection) echo "ddnss.de could not be reached" ;;
        *) echo "unexpected answer (HTTP ${DDNSS_HTTP})" ;;
    esac
}
