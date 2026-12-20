#!/usr/bin/env bash
# ==============================================================================
# Local tests of the ddnss.de app: builds the image and runs it against
# tests/stub_server.py. Nothing here talks to ddnss.de or Let's Encrypt.
#
# The stub runs in its own container on an internal Docker network without a
# route to the internet, so no request can leave the machine.
#
# Usage: tests/run-tests.sh            (needs Docker and Python 3)
# ==============================================================================
set -o errexit -o nounset -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${IMAGE:-ddnss-ha-app:test}"
KEY="0123456789abcdef0123456789abcdef"
WORK="$(mktemp -d)"
STUB_IMAGE="${STUB_IMAGE:-python:3.13-alpine}"
CONTAINER="ddnss-ha-app-test-$$"
STUB="ddnss-ha-app-stub-$$"
NETWORK="ddnss-ha-app-test-$$"
API="http://${STUB}:8080"
FAILED=0

cleanup() {
    docker rm -f "${CONTAINER}" "${STUB}" > /dev/null 2>&1 || true
    docker network rm "${NETWORK}" > /dev/null 2>&1 || true
    # Files the container wrote belong to root.
    docker run --rm -v "${WORK}:/w" --entrypoint sh "${IMAGE}" -c 'rm -rf /w/*' > /dev/null 2>&1 || true
    rm -rf "${WORK}"
}
trap cleanup EXIT

pass() { echo "  ok   $*"; }
fail() {
    echo "  FAIL $*"
    FAILED=1
    if docker inspect "${CONTAINER}" > /dev/null 2>&1; then
        logs | grep -v '^s6-rc' | tail -n 8 | sed 's/^/       | /'
    fi
}
check() {
    # check <description> <command...>
    local description="${1}"
    shift
    if "$@"; then pass "${description}"; else fail "${description}"; fi
}

state() { docker exec "${STUB}" wget -qO- "http://127.0.0.1:8080/_state"; }
mode() { docker exec "${STUB}" wget -qO- --post-data= "http://127.0.0.1:8080/_mode?mode=${1}" > /dev/null; }
logs() { docker logs "${CONTAINER}" 2>&1; }
log_has() { logs | grep -qF -- "${1}"; }
log_lacks() { ! logs | grep -qF -- "${1}"; }
requests() { state | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["requests"]))'; }

wait_for_requests() {
    # wait_for_requests <count> <timeout seconds>
    local deadline=$((SECONDS + ${2}))
    while (($(requests) < ${1})); do
        ((SECONDS >= deadline)) && return 1
        sleep 1
    done
}

wait_for_log() {
    local deadline=$((SECONDS + ${2}))
    until log_has "${1}"; do
        ((SECONDS >= deadline)) && return 1
        sleep 1
    done
}

# Python assertion over the stub state: py_state '<expression over s>'.
py_state() {
    state | python3 -c "import json,sys; s=json.load(sys.stdin); r=s['requests']; sys.exit(0 if (${1}) else 1)"
}

write_options() {
    cat > "${WORK}/options.json"
}

start_stub() {
    docker rm -f "${STUB}" > /dev/null 2>&1 || true
    docker run -d --name "${STUB}" --network "${NETWORK}" \
        -v "${ROOT}/tests:/tests:ro" -v "${WORK}:/work" "${STUB_IMAGE}" \
        python3 -I /tests/stub_server.py 8080 /work/options.json /work/requests.jsonl 0.0.0.0 > /dev/null
    for _ in $(seq 1 50); do
        state > /dev/null 2>&1 && return 0
        sleep 0.1
    done
    echo "stub did not start" >&2
    exit 1
}

start_app() {
    # FAKE_LE=1 replaces dehydrated with tests/fake-dehydrated.sh;
    # REGISTER_FAIL=1 makes its account registration fail.
    # NO_URL_OVERRIDE=1 leaves out DDNSS_URL_IPV4/6, so the URLs come from
    # api_domain; ip4./ip6.ddnss-production.de then resolve to the container
    # itself, where nothing listens, so no request leaves it.
    local -a extra=()
    if [[ -z "${NO_URL_OVERRIDE:-}" ]]; then
        extra+=(-e DDNSS_URL_IPV4="${API}/v4/upd.php" -e DDNSS_URL_IPV6="${API}/v6/upd.php")
    else
        extra+=(--add-host ip4.ddnss-production.de:127.0.0.1 --add-host ip6.ddnss-production.de:127.0.0.1)
    fi
    docker rm -f "${CONTAINER}" > /dev/null 2>&1 || true
    docker run --rm -v "${WORK}:/w" --entrypoint sh "${IMAGE}" -c 'rm -rf /w/ssl /w/data' > /dev/null
    mkdir -p "${WORK}/ssl" "${WORK}/data"
    cp "${WORK}/options.json" "${WORK}/data/options.json"
    [[ -z "${REGISTER_FAIL:-}" ]] || touch "${WORK}/data/fake-register-fail"
    [[ -z "${FAKE_LE:-}" ]] || extra+=(-v "${ROOT}/tests/fake-dehydrated.sh:/usr/bin/dehydrated:ro")
    docker run -d --name "${CONTAINER}" --network "${NETWORK}" "${extra[@]}" \
        -e SUPERVISOR_API="${API}" -e SUPERVISOR_TOKEN=test \
        -v "${WORK}/ssl:/ssl" -v "${WORK}/data:/data" "${IMAGE}" > /dev/null
}

network() {
    # network <interfaces JSON>: what the stub answers for /network/info.
    echo "{\"interfaces\": ${1}}" > "${WORK}/network.json"
}

options() {
    # options <update key> <hosts JSON> <ipv4> <ipv6> <accept_terms> [interval] [certfile]
    network '[]'
    write_options << EOF
{"update_key": ${1}, "hosts": ${2}, "ipv4": ${3}, "ipv6": ${4}, "interval": ${6:-300},
 "lets_encrypt": {"accept_terms": ${5}, "staging": true, "algo": "secp384r1",
                  "certfile": "${7:-fullchain.pem}", "keyfile": "privkey.pem"}}
EOF
}
running() { [[ $(docker inspect -f '{{.State.Running}}' "${CONTAINER}") == true ]]; }
calls_have() { grep -qxF -- "${1}" "${WORK}/data/dehydrated-calls"; }

echo "== build"
docker build --platform linux/amd64 -t "${IMAGE}" "${ROOT}/ddnss"
docker network create --internal "${NETWORK}" > /dev/null

echo "== dehydrated"
check "dehydrated runs and knows --separate-challenges" \
    bash -c "docker run --rm --entrypoint dehydrated '${IMAGE}' --help | grep -c -- '--separate-challenges' > /dev/null"
check "dig and openssl are installed" docker run --rm --entrypoint sh "${IMAGE}" -c 'command -v dig > /dev/null && command -v openssl > /dev/null'

echo "== IPv4 and IPv6 update"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de", "*.nas-zuhause.ddnss.de", "NAS-Zuhause.ddnss.de."]' true true false
start_stub
start_app
check "two requests within 30 s" wait_for_requests 2 30
check "IPv4 first, then IPv6" py_state 'r[0]["family"] == "v4" and r[1]["family"] == "v6"'
check "host list normalised and deduplicated" py_state 'all(x["params"]["host"] == "nas-zuhause.ddnss.de" for x in r)'
check "no ip, ip6 or txt parameters" py_state 'all(set(x["params"]) == {"key", "host"} for x in r)'
check "requests at least 5 s apart" py_state 'r[1]["t"] - r[0]["t"] >= 5'
check "user agent names the app" py_state 'r[0]["user_agent"].startswith("ddnss-home-assistant-app/")'
check "IPv4 success logged" log_has "IPv4: nas-zuhause.ddnss.de up to date (updated 1 host(s))"
check "IPv6 success logged" log_has "IPv6: nas-zuhause.ddnss.de up to date (updated 1 host(s))"
check "update key never logged" log_lacks "${KEY}"
sleep 3
check "no further request before the interval" py_state 'len(r) == 2'

echo "== IPv6 address of the host from the Supervisor"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true true false
network '[{"interface": "wlan0", "primary": false, "connected": true, "enabled": true,
           "ipv6": {"address": ["2001:db8:1::5/64"]}},
          {"interface": "end0", "primary": true, "connected": true, "enabled": true,
           "ipv6": {"address": ["fe80::1/64", "fd00::2/64", "2001:DB8:2::10/64"]}}]'
start_stub
start_app
check "two requests within 30 s" wait_for_requests 2 30
check "both go over IPv4" py_state 'all(x["family"] == "v4" for x in r)'
check "IPv4 request without ip6" py_state 'set(r[0]["params"]) == {"key", "host"}'
check "IPv6 request sends the primary global address" py_state 'r[1]["params"].get("ip6") == "2001:db8:2::10" and set(r[1]["params"]) == {"key", "host", "ip6"}'
check "address logged" log_has "IPv6: this Home Assistant host has the address 2001:db8:2::10"
check "IPv6 success logged" log_has "IPv6: nas-zuhause.ddnss.de up to date (updated 1 host(s))"

echo "== IPv6 only, no global address: falls back to ip6."
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' false true false
network '[{"interface": "end0", "primary": true, "connected": true, "enabled": true,
           "ipv6": {"address": ["fe80::1/64", "fd00::2/64"]}}]'
start_stub
start_app
check "one request within 30 s" wait_for_requests 1 30
check "goes to the IPv6 endpoint without ip6" py_state 'r[0]["family"] == "v6" and set(r[0]["params"]) == {"key", "host"}'
check "fallback logged" log_has "the Supervisor reports no global IPv6 address"

echo "== api_domain: URLs"
urls_are() {
    # urls_are <expected> <domain> [docker args...]: compares the result and the
    # two URLs common.sh builds for the domain (no network). Domain "-" only
    # sources common.sh, as the dehydrated hook does.
    local expected="${1}" domain="${2}" actual
    shift 2
    actual="$(docker run --rm --network none "$@" --entrypoint bash "${IMAGE}" -c \
        'source /usr/lib/ddnss/common.sh; if [[ "$1" == "-" ]]; then echo ok; elif ddnss::use_api_domain "$1"; then echo ok; else echo rejected; fi; echo "${DDNSS_URL_IPV4} ${DDNSS_URL_IPV6}"' \
        _ "${domain}" | tr '\n' ' ')"
    [[ "${actual% }" == "${expected}" ]] || { echo "       got: ${actual}"; return 1; }
}
check "unset means ddnss.de" urls_are "ok https://ip4.ddnss.de/upd.php https://ip6.ddnss.de/upd.php" ""
check "ddnss-production.de" urls_are "ok https://ip4.ddnss-production.de/upd.php https://ip6.ddnss-production.de/upd.php" ddnss-production.de
check "ddnss-staging.de" urls_are "ok https://ip4.ddnss-staging.de/upd.php https://ip6.ddnss-staging.de/upd.php" ddnss-staging.de
check "other domains rejected" urls_are "rejected https://ip4.ddnss.de/upd.php https://ip6.ddnss.de/upd.php" example.com
check "hook inherits the domain" urls_are "ok https://ip4.ddnss-staging.de/upd.php https://ip6.ddnss-staging.de/upd.php" - -e DDNSS_API_DOMAIN=ddnss-staging.de
check "hook without domain uses ddnss.de" urls_are "ok https://ip4.ddnss.de/upd.php https://ip6.ddnss.de/upd.php" -
check "hook ignores a foreign inherited domain" urls_are "ok https://ip4.ddnss.de/upd.php https://ip6.ddnss.de/upd.php" - -e DDNSS_API_DOMAIN=evil.example
check "test overrides win over api_domain" urls_are "ok http://stub/v4 http://stub/v6" ddnss-staging.de -e DDNSS_URL_IPV4=http://stub/v4 -e DDNSS_URL_IPV6=http://stub/v6

host_domain_is() {
    # host_domain_is <expected> <host name>: ddnss::api_domain_of_host (no network).
    local actual
    actual="$(docker run --rm --network none --entrypoint bash "${IMAGE}" -c \
        'source /usr/lib/ddnss/common.sh; ddnss::api_domain_of_host "$1"' _ "${2}")"
    [[ "${actual}" == "${1}" ]] || { echo "       got: ${actual}"; return 1; }
}
check "host in ddnss.de" host_domain_is ddnss.de nas.ddnss.de
check "host in dyn.ddnss.de" host_domain_is ddnss.de nas.dyn.ddnss.de
check "host in another legacy zone" host_domain_is ddnss.de nas.home-webserver.de
check "host in ddnss-staging.de" host_domain_is ddnss-staging.de nas.ddnss-staging.de
check "host one level deeper" host_domain_is ddnss-staging.de nas.dyn.ddnss-staging.de
check "wildcard two levels deeper" host_domain_is ddnss-production.de '*.nas.dyn.ddnss-production.de'
check "trailing dot" host_domain_is ddnss-staging.de nas.ddnss-staging.de.
check "only at a label boundary" host_domain_is ddnss.de nas.myddnss-staging.de
check "test domain inside a foreign name" host_domain_is ddnss.de nas.ddnss-staging.de.example.com

echo "== api_domain in the app"
api_domain_options() {
    # api_domain_options <domain JSON> [hosts JSON]
    write_options << EOF
{"update_key": "${KEY}", "hosts": ${2:-[\"nas-zuhause.ddnss.de\"]}, "ipv4": true, "ipv6": true, "interval": 300,
 "lets_encrypt": {"accept_terms": false, "staging": true, "algo": "secp384r1",
                  "certfile": "fullchain.pem", "keyfile": "privkey.pem"},
 "api_domain": ${1}}
EOF
}
api_domain_options '"host"' '["nas.dyn.ddnss-production.de", "*.nas.dyn.ddnss-production.de"]'
start_stub
NO_URL_OVERRIDE=1 start_app
check "host: requests target ip4.ddnss-production.de" wait_for_log "requests go to https://ip4.ddnss-production.de/upd.php and https://ip6.ddnss-production.de/upd.php" 30
check "IPv4 request attempted there" wait_for_log "IPv4: ddnss.de could not be reached" 30
check "IPv6 hint names ip6.ddnss-production.de" wait_for_log "IPv6: ip6.ddnss-production.de could not be reached" 30
check "nothing reached the stub" py_state 'len(r) == 0'
check "update key never logged" log_lacks "${KEY}"
api_domain_options '"host"' '["nas.ddnss-staging.de"]'
start_stub
start_app
check "stub override still wins" wait_for_requests 2 30
check "request carries the host" py_state 'r[0]["params"]["host"] == "nas.ddnss-staging.de"'
check "test domain named in the log" log_has "API domain ddnss-staging.de"
api_domain_options '"host"' '["nas.dyn.ddnss.de", "all"]'
start_stub
start_app
check "host with legacy zone and all: ddnss.de" wait_for_requests 1 30
check "no test domain warning" log_lacks "API domain"
api_domain_options '"host"' '["nas.ddnss.de", "nas.ddnss-staging.de"]'
start_stub
start_app
check "mixed domains are fatal" wait_for_log "all host names must belong to the same domain" 30
check "no request sent" py_state 'len(r) == 0'
api_domain_options '"ddnss.de"' '["nas.ddnss-staging.de"]'
start_stub
start_app
check "ddnss.de ignores the host domain" wait_for_requests 1 30
check "no test domain warning" log_lacks "API domain"
api_domain_options '"ddnss-production.de"'
start_stub
start_app
check "old value is fatal" wait_for_log "api_domain must be ddnss.de or host" 30
check "no request sent" py_state 'len(r) == 0'
api_domain_options 'null'
start_stub
start_app
check "api_domain null means ddnss.de" wait_for_requests 1 30
check "no test domain warning" log_lacks "API domain"

echo "== daily update limit (ucount)"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false false
start_stub
mode ucount
start_app
check "ucount logged" wait_for_log "daily update limit of a host is reached (ucount)" 30
check "backs off for 600 s" log_has "Waiting 600 s before the next request"

echo "== daily update limit of one of several hosts (ucount)"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de", "kamera.ddnss.de"]' true true false
start_stub
mode ucount
start_app
check "ucount of one host logged" wait_for_log "the other hosts were updated" 30
check "IPv6 still sent" wait_for_requests 2 30
check "no backoff" log_lacks "before the next request"

echo "== suspended account (disabled)"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false false
start_stub
mode disabled
start_app
check "disabled logged" wait_for_log "the account is suspended (disabled)" 30
check "backs off for 600 s" log_has "Waiting 600 s before the next request"

echo "== HTTP 503 (anti-flooding)"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true true false
start_stub
mode flood
start_app
check "503 logged" wait_for_log "HTTP 503" 30
check "backs off for 600 s" log_has "Waiting 600 s before the next request"
sleep 8
check "IPv6 skipped after a refused IPv4 request" py_state 'len(r) == 1'

echo "== refusal with an interval above the backoff cap"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false false 7200
start_stub
mode flood
start_app
check "503 logged" wait_for_log "HTTP 503" 30
check "never waits less than the interval" log_has "Waiting 7200 s before the next request"

echo "== wrong update key"
options '"ffffffffffffffffffffffffffffffff"' '["nas-zuhause.ddnss.de"]' true false false
start_stub
start_app
check "badauth logged" wait_for_log "the update key was rejected (badauth)" 30
check "backs off for 600 s" log_has "Waiting 600 s before the next request"
check "wrong key never logged" log_lacks "ffffffffffffffffffffffffffffffff"

echo "== unknown host in the list"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de", "gibt-es-nicht.ddnss.de"]' true false false
start_stub
start_app
check "partial update logged" wait_for_log "only 1 of the requested hosts were updated" 30
check "no backoff for a partial update" log_lacks "Waiting"

echo "== HTTP 500"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false false
start_stub
mode error500
start_app
check "unexpected status logged" wait_for_log "unexpected HTTP status 500" 30

echo "== host all with Let's Encrypt"
options "\"${KEY}\"" '["all"]' true false true
start_stub
start_app
check "certificate needs host names" wait_for_log "Let's Encrypt needs host names" 30
check "all updates every host" wait_for_log "IPv4: all up to date (updated 2 host(s))" 30

echo "== certificate for wildcard names only (fake dehydrated)"
options "\"${KEY}\"" '["*.nas-zuhause.ddnss.de"]' true false true
start_stub
FAKE_LE=1 start_app
check "certificate saved to /ssl" wait_for_log "New certificate saved as /ssl/fullchain.pem" 30
check "IP update goes to the base host" py_state 'r[0]["params"]["host"] == "nas-zuhause.ddnss.de"'
check "dehydrated gets the wildcard name" calls_have '*.nas-zuhause.ddnss.de'
check "dehydrated gets a valid alias" calls_have 'nas-zuhause.ddnss.de'
check "certificate stored under the alias" grep -qF 'for *.nas-zuhause.ddnss.de' "${WORK}/data/letsencrypt-staging/nas-zuhause.ddnss.de/fullchain.pem"
check "certificate in /ssl" grep -qF 'for *.nas-zuhause.ddnss.de' "${WORK}/ssl/fullchain.pem"
check "no issue error" log_lacks "could not be issued"

echo "== certificate for host and wildcard keeps its directory"
options "\"${KEY}\"" '["*.nas-zuhause.ddnss.de", "nas-zuhause.ddnss.de"]' true false true
start_stub
FAKE_LE=1 start_app
check "certificate saved to /ssl" wait_for_log "New certificate saved as /ssl/fullchain.pem" 30
check "plain name first, same directory" grep -qF 'for nas-zuhause.ddnss.de *.nas-zuhause.ddnss.de' "${WORK}/data/letsencrypt-staging/nas-zuhause.ddnss.de/fullchain.pem"

echo "== Let's Encrypt registration fails at startup"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false true
start_stub
FAKE_LE=1 REGISTER_FAIL=1 start_app
check "retry announced" wait_for_log "Could not register with Let's Encrypt; next attempt in 60 minutes" 30
check "IP update still runs" wait_for_log "IPv4: nas-zuhause.ddnss.de up to date" 30
check "no longer says until restart" log_lacks "until the app restarts"
check "app keeps running" running

echo "== certificate copy to /ssl fails"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false true 300 "missing/fullchain.pem"
start_stub
FAKE_LE=1 start_app
check "service logs the copy error" wait_for_log "Could not copy the current certificate to /ssl/missing/fullchain.pem" 30
check "hook logs the copy error" log_has "Could not copy the certificate to /ssl/missing/fullchain.pem"
check "dehydrated reports the hook failure" log_has "deploy_cert hook returned with non-zero exit code"
check "no success claimed" log_lacks "New certificate saved"
sleep 3
check "app keeps running" running

echo "== missing update key"
options 'null' '["nas-zuhause.ddnss.de"]' true false false
start_stub
start_app
check "fatal message" wait_for_log "Please set the option update_key" 30
sleep 3
check "container stopped" bash -c "[[ \$(docker inspect -f '{{.State.Running}}' '${CONTAINER}') == false ]]"

echo "== dehydrated hook against the stub"
options "\"${KEY}\"" '["nas-zuhause.ddnss.de"]' true false false
start_stub
hook() {
    docker run --rm --network "${NETWORK}" --entrypoint /usr/lib/ddnss/hook.sh \
        -e DDNSS_URL_IPV4="${API}/v4/upd.php" \
        -e DDNSS_TXT_URL="${API}/v4/upd.php" \
        -e DDNSS_UPDATE_KEY="${KEY}" -e DDNSS_CERTFILE="${CERTFILE:-fullchain.pem}" -e DDNSS_KEYFILE=privkey.pem \
        -e DDNSS_NAMESERVERS="${NAMESERVERS:-none}" -e DDNSS_PROPAGATION_TIMEOUT=6 \
        -e DDNSS_MIN_GAP=5 -e DDNSS_STATE_FILE=/hookstate/last \
        -v "${WORK}/hookstate:/hookstate" -v "${WORK}/ssl:/ssl" -v "${WORK}/certs:/certs:ro" \
        "${IMAGE}" "$@" 2>&1
}
hook_ip6() {
    docker run --rm --network "${NETWORK}" --entrypoint /usr/lib/ddnss/hook.sh \
        -e DDNSS_TXT_URL="${API}/v4/upd.php" -e DDNSS_TXT_IP6=2001:db8:2::10 \
        -e DDNSS_UPDATE_KEY="${KEY}" -e DDNSS_CERTFILE=fullchain.pem -e DDNSS_KEYFILE=privkey.pem \
        -e DDNSS_NAMESERVERS=none -e DDNSS_PROPAGATION_TIMEOUT=6 \
        -e DDNSS_MIN_GAP=5 -e DDNSS_STATE_FILE=/hookstate/last \
        -v "${WORK}/hookstate:/hookstate" "${IMAGE}" "$@" 2>&1
}
mkdir -p "${WORK}/hookstate" "${WORK}/certs" "${WORK}/ssl"
out="$(hook deploy_challenge nas-zuhause.ddnss.de unused token-one)"
check "deploy_challenge sets the TXT record" py_state 's["txt"].get("nas-zuhause.ddnss.de") == ["token-one"] and r[-1]["params"]["txtm"] == "1" and r[-1]["params"]["txt"] == "token-one"'
out="$(hook deploy_challenge '*.nas-zuhause.ddnss.de' unused token-two)"
check "wildcard challenge goes to the host" py_state 's["txt"].get("nas-zuhause.ddnss.de") == ["token-two"] and r[-1]["params"]["host"] == "nas-zuhause.ddnss.de"'
out="$(hook clean_challenge nas-zuhause.ddnss.de unused token-two)"
check "clean_challenge deletes the TXT records" py_state 's["txt"].get("nas-zuhause.ddnss.de") == [] and r[-1]["params"]["txtm"] == "2" and "txt" not in r[-1]["params"]'
check "hook requests at least 5 s apart" py_state 'all(b["t"] - a["t"] >= 5 for a, b in zip(r, r[1:]))'
check "TXT requests go to the IPv4 endpoint" py_state 'all(x["family"] == "v4" for x in r)'
check "hook output has no key" bash -c "! grep -qF '${KEY}' <<< '${out}'"
out="$(hook_ip6 deploy_challenge nas-zuhause.ddnss.de unused token-ip6)"
check "IPv6-only TXT request carries ip6" py_state 'r[-1]["params"].get("ip6") == "2001:db8:2::10" and r[-1]["params"]["txtm"] == "1" and r[-1]["family"] == "v4"'
out="$(hook_ip6 clean_challenge nas-zuhause.ddnss.de unused token-ip6)"
check "IPv6-only TXT delete carries ip6" py_state 'r[-1]["params"].get("ip6") == "2001:db8:2::10" and r[-1]["params"]["txtm"] == "2"'
check "other TXT requests without ip6" py_state 'all("ip6" not in x["params"] for x in r[:-2])'
out="$(NAMESERVERS="${STUB}" hook deploy_challenge nas-zuhause.ddnss.de unused token-three)"
check "propagation timeout is a warning, not a failure" grep -qF "not yet visible on ${STUB} after 6 s" <<< "${out}"
mode badauth
if hook deploy_challenge nas-zuhause.ddnss.de unused token-four > "${WORK}/hook.out"; then
    fail "deploy_challenge fails on badauth"
else
    pass "deploy_challenge fails on badauth"
fi
check "badauth explained" grep -qF "Could not set the TXT record of nas-zuhause.ddnss.de: the update key was rejected" "${WORK}/hook.out"
echo "fullchain" > "${WORK}/certs/fullchain.pem"
echo "key" > "${WORK}/certs/privkey.pem"
hook deploy_cert nas-zuhause.ddnss.de /certs/privkey.pem /certs/cert.pem /certs/fullchain.pem /certs/chain.pem 0 > /dev/null
check "deploy_cert copies to /ssl" bash -c "[[ \$(cat '${WORK}/ssl/fullchain.pem') == fullchain && \$(cat '${WORK}/ssl/privkey.pem') == key ]]"
if CERTFILE=missing/fullchain.pem hook deploy_cert nas-zuhause.ddnss.de /certs/privkey.pem /certs/cert.pem /certs/fullchain.pem /certs/chain.pem 0 > "${WORK}/hook.out"; then
    fail "deploy_cert fails when the copy fails"
else
    pass "deploy_cert fails when the copy fails"
fi
check "copy error explained" grep -qF "Could not copy the certificate to /ssl/missing/fullchain.pem" "${WORK}/hook.out"
check "no success claimed" bash -c "! grep -qF 'New certificate saved' '${WORK}/hook.out'"

echo
if ((FAILED)); then
    echo "SOME TESTS FAILED"
    exit 1
fi
echo "ALL TESTS PASSED"
