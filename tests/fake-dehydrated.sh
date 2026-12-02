#!/usr/bin/env bash
# ==============================================================================
# Stand-in for dehydrated in the local tests: never talks to Let's Encrypt.
#
# Records every call (one argument per line, calls separated by "--") in
# /data/dehydrated-calls and behaves like dehydrated 0.8.0 where the app
# depends on it:
#   --register      creates an account directory under BASEDIR; fails while
#                   /data/fake-register-fail exists
#   --cron          refuses a wildcard certificate without a valid alias (as
#                   the real script does), otherwise writes a certificate to
#                   <--out>/<alias> and runs the hook's deploy_cert
# ==============================================================================
set -o errexit -o nounset -o pipefail

{
    printf '%s\n' "$@"
    echo "--"
} >> /data/dehydrated-calls

mode="" config="" out="" alias="" hook=""
domains=()
while (($# > 0)); do
    case "${1}" in
        --register) mode=register ;;
        --cron) mode=cron ;;
        --config) config="${2}"; shift ;;
        --out) out="${2}"; shift ;;
        --alias) alias="${2}"; shift ;;
        --hook) hook="${2}"; shift ;;
        --domain) domains+=("${2}"); shift ;;
        --algo | --challenge) shift ;;
    esac
    shift
done

case "${mode}" in
    register)
        [[ ! -e /data/fake-register-fail ]] || { echo "ERROR: fake registration failure" >&2; exit 1; }
        basedir="$(sed -n 's/^BASEDIR="\(.*\)"$/\1/p' "${config}")"
        mkdir -p "${basedir}/accounts/fake"
        echo "{}" > "${basedir}/accounts/fake/registration_info.json"
        ;;
    cron)
        [[ -n "${alias}" ]] || alias="${domains[0]}"
        if [[ "${alias:0:2}" == "*." ]]; then
            echo "ERROR: Please define a valid alias for your ${domains[0]} wildcard-certificate." >&2
            exit 1
        fi
        certdir="${out}/${alias}"
        mkdir -p "${certdir}"
        echo "fake fullchain for ${domains[*]}" > "${certdir}/fullchain.pem"
        echo "fake key" > "${certdir}/privkey.pem"
        "${hook}" deploy_cert "${domains[0]}" "${certdir}/privkey.pem" "${certdir}/cert.pem" \
            "${certdir}/fullchain.pem" "${certdir}/chain.pem" 0 \
            || { echo "ERROR: deploy_cert hook returned with non-zero exit code" >&2; exit 1; }
        ;;
esac
