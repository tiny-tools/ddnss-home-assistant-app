# ddnss.de apps for Home Assistant

Home Assistant app repository of [ddnss.de](https://ddnss.de), the free DynDNS (dynamic DNS) service.

[![Add this repository to your Home Assistant instance.](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Ftiny-tools%2Fddnss-home-assistant-app)

Or add it by hand: **Settings** > **Apps** > **Install app** > menu (three dots) > **Repositories**, then
`https://github.com/tiny-tools/ddnss-home-assistant-app`.

## Apps

### [ddnss.de](./ddnss)

Keeps the A and AAAA records of your ddnss.de hosts current and gets a Let's Encrypt certificate for them (DNS-01).

The [ddnss.de integration](https://ddnss.de/en/docs/home-assistant) is the alternative for installations without
apps (Home Assistant Container or Core): it updates the hosts, but does not manage certificates.

## Development

This repository is kept in the ddnss.de monorepo under `integrations/home-assistant-app/` and published as its own
GitHub repository.

- `ddnss/`: the app (`config.yaml`, `Dockerfile`, s6-overlay service in `rootfs/`, documentation, translations).
- `tests/run-tests.sh`: builds the image and runs it against a local stub of the update API
  (`tests/stub_server.py`). It never contacts ddnss.de or Let's Encrypt. Needs Docker and Python 3.
- `.github/workflows/`: builds the multi-arch image with the Home Assistant builder actions and publishes it to
  GHCR on pushes to `main` (the image tag is the `version` in `ddnss/config.yaml`).

Release: raise `version` in `ddnss/config.yaml`, add a `CHANGELOG.md` entry, push to `main`, and check that the image
tag exists and the GHCR package is public before announcing it. Never push a different image under an existing tag.

## License

MIT, see [LICENSE](LICENSE).
