# ddnss.de apps for Home Assistant

Home Assistant app repository of [ddnss.de](https://ddnss.de), the free DynDNS (dynamic DNS) service and DuckDNS
alternative: the app keeps your host names current over IPv4 and IPv6 and gets Let's Encrypt certificates for them
through the DNS-01 challenge. Apps were called add-ons before Home Assistant 2026.2.

The app is made by the operator of ddnss.de (Tiny Tools Microservices GmbH), not by the Home Assistant project. It
is free and open source (MIT license). Guide on the website:
[ddnss.de/en/docs/home-assistant-app](https://ddnss.de/en/docs/home-assistant-app) (German:
[ddnss.de/docs/home-assistant-app](https://ddnss.de/docs/home-assistant-app)).

[![Add this repository to your Home Assistant instance.](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Ftiny-tools%2Fddnss-home-assistant-app)

Or add it by hand: **Settings** > **Apps** > **Install app** > menu (three dots) > **Repositories**, then
`https://github.com/tiny-tools/ddnss-home-assistant-app`. Apps are available on Home Assistant OS.

## Apps

### [ddnss.de](./ddnss)

Keeps the A and AAAA records of your ddnss.de hosts current and gets a Let's Encrypt certificate for them (DNS-01).

The [ddnss.de integration](https://ddnss.de/en/docs/home-assistant-integration) is the alternative for installations without
apps (Home Assistant Container or Core): it updates the hosts, but does not manage certificates.

## Development

This repository is a mirror of `integrations/home-assistant-app/` in the ddnss.de monorepo. Issues are welcome here.
Changes are made upstream and arrive here with the next mirror run, so pull requests are not merged directly.

- `ddnss/`: the app (`config.yaml`, `Dockerfile`, s6-overlay service in `rootfs/`, documentation, translations).
- `tests/run-tests.sh`: builds the image and runs it against a local stub of the update API
  (`tests/stub_server.py`). It never contacts ddnss.de or Let's Encrypt. Needs Docker and Python 3.
- `.github/workflows/`: builds the multi-arch image with the Home Assistant builder actions and publishes it to
  GHCR on pushes to `main` (the image tag is the `version` in `ddnss/config.yaml`).

Release: raise `version` in `ddnss/config.yaml`, add a `CHANGELOG.md` entry, push to `main`, and check that the image
tag exists and the GHCR package is public before announcing it. Never push a different image under an existing tag.

## License

MIT, see [LICENSE](LICENSE).
