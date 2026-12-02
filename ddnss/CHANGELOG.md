# Changelog

## 0.1.0

- First version: updates the A and AAAA records of ddnss.de hosts through `ip4.ddnss.de` and `ip6.ddnss.de`.
- Let's Encrypt certificates through DNS-01 (dehydrated), including `*.host` wildcards, written to `/ssl`.
- Backs off after refused requests (HTTP 503, wrong update key) and keeps requests at least 5 seconds apart.
- Hidden option `api_domain` (ddnss.de, ddnss-production.de or ddnss-staging.de) for tests before and after migrations.
