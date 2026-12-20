# Changelog

## 0.3.3

- `ucount` with several hosts no longer slows the app down: ddnss.de still updates the other hosts, so the app
  logs a warning, keeps its interval and goes on with IPv6. With a single host it backs off as before.

## 0.3.2

- Clearer message for `nohost`: besides a misspelled or unknown host name it names an update key that is limited
  to other hosts.

## 0.3.1

- Recognises the answers `ucount` (daily update limit of the account reached) and `disabled` (account suspended) and
  backs off as for HTTP 503. Reads the
  plural "Updated N hostnames." for several hosts.

## 0.3.0

- Hidden option `api_domain` now has two values: `ddnss.de` (default) and `host`, which takes the domain from the host
  names, also several levels deep (`nas.dyn.ddnss-staging.de` goes to `ddnss-staging.de`). The old values
  `ddnss-production.de` and `ddnss-staging.de` are gone and are not converted: an installation that set one of them
  does not start after the update until the option is changed to `host` by hand (app configuration, "Show unused
  optional configuration options").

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
