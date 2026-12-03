# Changelog

## 0.2.0

- IPv6: the AAAA record gets the public IPv6 address of the Home Assistant host from the Supervisor, sent as `ip6=`
  over IPv4. IPv6 in the Supervisor's Docker network is no longer needed; without a public address the app falls back
  to `ip6.ddnss.de` as before.
- With IPv6 only (DS-Lite lines), the Let's Encrypt TXT requests carry the IPv6 address too and leave the A record
  alone.

## 0.1.0

- First version: updates the A and AAAA records of ddnss.de hosts through `ip4.ddnss.de` and `ip6.ddnss.de`.
- Let's Encrypt certificates through DNS-01 (dehydrated), including `*.host` wildcards, written to `/ssl`.
- Backs off after refused requests (HTTP 503, wrong update key) and keeps requests at least 5 seconds apart.
- Hidden option `api_domain` (ddnss.de, ddnss-production.de or ddnss-staging.de) for tests before and after migrations.
