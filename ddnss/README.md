# Home Assistant App: ddnss.de

Free DynDNS (dynamic DNS) from [ddnss.de](https://ddnss.de) for Home Assistant, with Let's Encrypt certificates: a
DuckDNS alternative with IPv4 and IPv6.

![Supports aarch64 Architecture][aarch64-shield]
![Supports amd64 Architecture][amd64-shield]

## About

The app keeps the A and AAAA records of your ddnss.de hosts pointed at your Home Assistant installation and gets a
Let's Encrypt certificate for them through the DNS-01 challenge, so Home Assistant is reachable over HTTPS from
anywhere. It needs only the update key of your ddnss.de account. The documentation tab explains the options; the
full guide is at [ddnss.de/en/docs/home-assistant-app](https://ddnss.de/en/docs/home-assistant-app).

Die App hält die A- und AAAA-Records Ihrer ddnss.de-Hosts aktuell und bezieht ein Let's-Encrypt-Zertifikat dafür.
Eine deutsche Anleitung finden Sie im Reiter „Dokumentation“ und unter
[ddnss.de/docs/home-assistant-app](https://ddnss.de/docs/home-assistant-app).

[aarch64-shield]: https://img.shields.io/badge/aarch64-yes-green.svg
[amd64-shield]: https://img.shields.io/badge/amd64-yes-green.svg
