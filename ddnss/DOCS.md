# Home Assistant App: ddnss.de

This Home Assistant app keeps your [ddnss.de](https://ddnss.de) host names pointed at your Home Assistant
installation over IPv4 and IPv6 and can get a free Let's Encrypt certificate for them, so you can reach Home
Assistant from outside over HTTPS. ddnss.de is a free DynDNS (dynamic DNS) service and a DuckDNS alternative.

The app uses the same update API as routers and scripts and needs only the update key of your account. It is made by
the operator of ddnss.de, not by the Home Assistant project. Full guide:
[ddnss.de/en/docs/home-assistant-app](https://ddnss.de/en/docs/home-assistant-app).

_Deutsche Anleitung: siehe [unten](#deutsch)._

## Installation

Apps (called add-ons before Home Assistant 2026.2) are available on Home Assistant OS.

1. In Home Assistant, go to **Settings** > **Apps** > **Install app**, open the menu (three dots) > **Repositories** and
   add `https://github.com/tiny-tools/ddnss-home-assistant-app`.
2. Find the "ddnss.de" app and click it.
3. Click **Install**.

## How to use

1. Sign in at [ddnss.de](https://ddnss.de) and create a host, for example `nas-zuhause.ddnss.de`.
2. Open the Control Center page "Update-Zugangsdaten" (update credentials) and copy the update key. It must be valid
   for the hosts the app should update.
3. Enter the update key and the host names in the app configuration and start the app.
4. Check the app log: it shows one line per update.

## Configuration

```yaml
update_key: "your update key"
hosts:
  - nas-zuhause.ddnss.de
ipv4: true
ipv6: false
interval: 300
lets_encrypt:
  accept_terms: true
  staging: false
  algo: secp384r1
  certfile: fullchain.pem
  keyfile: privkey.pem
```

To use the certificate in Home Assistant, add this to your `configuration.yaml` and restart Home Assistant:

```yaml
http:
  ssl_certificate: /ssl/fullchain.pem
  ssl_key: /ssl/privkey.pem
```

Forward a port on your router (for example 443 to port 8123 of Home Assistant) to reach it from outside.

### Option: `update_key`

The update key from the Control Center page "Update-Zugangsdaten". Your website login (e-mail and password) does not
work here. If the key is valid for selected hosts only, every host name below must be one of them.

### Option: `hosts`

The full host names to update, for example `nas-zuhause.ddnss.de`. Several hosts are sent in one request.

- `all` updates every host the update key covers. Certificates need real names, so add the host names as well if you
  want a certificate.
- `*.nas-zuhause.ddnss.de` adds a wildcard name to the certificate (for subdomains such as
  `grafana.nas-zuhause.ddnss.de`). The IP update then updates `nas-zuhause.ddnss.de`. A wildcard name does not cover
  `nas-zuhause.ddnss.de` itself; add that name too if the certificate should. Wildcard records themselves are a host
  setting in the Control Center.

### Option: `ipv4`

`true` (default) sets the A record of the hosts to the public IPv4 address of this Home Assistant installation. The
app sends the request to `ip4.ddnss.de`, which takes the address the request comes from.

### Option: `ipv6`

`true` sets the AAAA record of the hosts to the global IPv6 address of this Home Assistant host. The app asks the
Supervisor for the addresses of the host (primary network interface first) and sends the first public one
(`2000::/3`, not `fd…` or `fe80…`) as `ip6=` over IPv4. This needs no IPv6 in the Supervisor's Docker network.

If the Supervisor reports no public IPv6 address, the app falls back to `ip6.ddnss.de`, which takes the address the
request comes from; that needs IPv6 for the Supervisor's Docker network (`ha docker options --enable-ipv6=true`, then
reboot the host).

The AAAA record points at the Home Assistant host itself, not at your router, so your router's firewall must allow
incoming connections to that address and port (on a FRITZ!Box: a port sharing for the Home Assistant device with
"IPv6" switched on). If the host uses temporary IPv6 addresses (privacy extensions), switch them off: the app may
then report a temporary address, which changes regularly and which router rules usually do not cover. Leave the option
off if your hosts
should have no AAAA record or if another device updates it.

**DS-Lite and other lines without a public IPv4 address** (common with cable and fibre providers): connections from
outside can only reach Home Assistant over IPv6. Use `ipv4: false` and `ipv6: true`, and switch off "Als A-Eintrag
ausliefern" for the host in the Control Center, so IPv4-only clients do not try the provider's shared address. Devices
then need IPv6 too; most mobile networks have it, some hotel and office Wi-Fi networks do not.

### Option: `interval`

Seconds between two updates; at least and by default 300. ddnss.de answers unchanged addresses with the same
"Updated" message, so a short interval costs nothing but requests.

### Option group: `lets_encrypt`

#### Option: `lets_encrypt.accept_terms`

Set it to `true` once you have read and accepted the Let's Encrypt
[Subscriber Agreement](https://letsencrypt.org/repository/). The app then gets one certificate for all host names
(including wildcard names) and checks it every 12 hours. It is renewed 32 days before it expires. If the app cannot
reach Let's Encrypt at startup (for example because the network is not up yet), it tries again every hour.

Home Assistant reads the certificate only when it starts. After a renewal it keeps serving the old certificate until
the next restart of Home Assistant (restarting the app is not enough). Restart Home Assistant at some point within the
32 days before the old certificate expires, or let an automation do it, for example every Monday at 4 a.m.:

```yaml
automation:
  - alias: "Weekly restart for renewed certificates"
    triggers:
      - trigger: time
        at: "04:00:00"
    conditions:
      - condition: time
        weekday: mon
    actions:
      - action: homeassistant.restart
```

**Important: while a certificate is issued, the app replaces all TXT records of the host names with the challenge
value and deletes them afterwards.** If you keep TXT records on these hosts (for example SPF for your own mail
server), set them again afterwards or use a separate host for the certificate.

#### Option: `lets_encrypt.staging`

`true` uses the Let's Encrypt staging environment. Use it to test your setup: its certificates are not trusted by
browsers, but its limits are much higher. Staging and production certificates are stored separately; switch back to
`false` for a real certificate.

#### Option: `lets_encrypt.algo`

Algorithm of the private key: `rsa`, `prime256v1` or `secp384r1` (default).

#### Option: `lets_encrypt.certfile` and `lets_encrypt.keyfile`

File names of the full certificate chain (default `fullchain.pem`) and the private key (default `privkey.pem`) in
`/ssl`. Other apps (for example NGINX or Mosquitto) can use the same files.

Only one app may write these files. The DuckDNS app and the Let's Encrypt app use the same default names; if one of
them still issues certificates, it overwrites the certificate of this app and the other way round. When you switch
from DuckDNS, stop the DuckDNS app (or turn off its Let's Encrypt option) before you set the default file names here.

### Option: `api_domain` (hidden)

For testing before and after migrations; leave at `ddnss.de`. Shown under "Show unused optional configuration
options". Allowed values:

- `ddnss.de` (default): requests go to `ip4.ddnss.de` and `ip6.ddnss.de`, whatever the host names are.
- `host`: the app takes the domain from the host names. Hosts in the test domains `ddnss-production.de` and
  `ddnss-staging.de` of the new ddnss.de system, at any depth (for example `nas.dyn.ddnss-staging.de`), are updated
  through `ip4.<test domain>` and `ip6.<test domain>`; hosts in every other zone (`ddnss.de`, `dyn.ddnss.de`,
  `ddnss.ch`, `home-webserver.de` and so on) through ddnss.de. All host names must then belong to the same domain,
  otherwise the app stops with an error. The update key must exist in that system.

No other server can be chosen, so the update key only ever goes to ddnss.de or one of its test domains.

## How it works

- Every interval the app sends one request for IPv4 and, if enabled, one for IPv6, each with all host names.
- Requests are at least 5 seconds apart, below the anti-flooding limit of ddnss.de (more than 6 requests in 20
  seconds block the address for a short time).
- If ddnss.de refuses a request (HTTP 503: anti-flooding; "ucount": daily update limit of the only host reached;
  "disabled": account suspended) or rejects the update key, the app waits twice the interval before it tries again,
  and doubles the wait with every further refusal up to an hour, but never less than the interval. Certificates are not touched while requests are
  refused. With several hosts "ucount" is no refusal: ddnss.de still updates the other hosts, so the app logs a
  warning and keeps its interval.
- For a certificate, each name is validated on its own (DNS-01): the app sets the TXT record with `txtm=1`, waits
  until all nameservers of ddnss.de serve it, lets Let's Encrypt check it, and deletes the TXT records with `txtm=2`.
  Like an IP update, these requests also set the address of the host, through the same endpoint as the IP update.
  With `ipv6` only they carry the host's IPv6 address as `ip6=` and leave the A record alone. With both `ipv4` and
  `ipv6` off they go to `ip4.ddnss.de` and set the A record to the public IPv4 address.
- Free accounts keep at most 3 TXT records per host and up to 60 changing updates per host a day. One certificate run uses two
  changing updates per name.
- The update key never appears in the log.

## Troubleshooting

- **"the update key was rejected (badauth)"**: copy the key again from the Control Center.
- **"only N of the requested hosts were updated"** or **"nohost"**: a host name is misspelled, belongs to another
  account, or the key is not allowed for it (an update key can be limited to selected hosts in the Control Center).
- **"HTTP 503"**: too many requests from your network (for example several devices updating the same hosts). The app
  backs off on its own.
- **"disabled"**: the account is suspended. The Control Center shows the reason; the app backs off on its own.
- **"ucount"**: the daily update limit of a host is reached (only updates that change an address count). With one
  host the app backs off on its own; with several hosts the others are still updated.
- **IPv6: "the Supervisor reports no global IPv6 address"**: the router does not give the Home Assistant host a
  public IPv6 address (check the IPv6 settings of the router and of Home Assistant under Settings → System → Network).
- **IPv6: "ip6.ddnss.de could not be reached"**: only after the fallback above; the Home Assistant host has no IPv6
  connectivity, or IPv6 is off for the Supervisor's Docker network.
- **The browser shows an old certificate or a wrong name** (for example a duckdns.org name): restart Home Assistant;
  it loads the certificate only at startup. If the log does not say "Certificate copied to /ssl/…", another app (such
  as DuckDNS) writes the same files.
- **Certificate fails**: try `staging: true` first. Make sure no other device or script changes the TXT records of
  the same hosts at the same time.

## Support

Questions and problems: [ddnss.de](https://ddnss.de) or the issue tracker of the
[repository](https://github.com/tiny-tools/ddnss-home-assistant-app/issues).

---

## Deutsch

Die App ddnss.de für Home Assistant hält Ihre Hostnamen bei ddnss.de, dem kostenlosen DynDNS-Dienst und einer
Alternative zu DuckDNS, über IPv4 und IPv6 auf die Adresse Ihrer Home-Assistant-Installation aktuell und kann dafür
ein kostenloses Let's-Encrypt-Zertifikat beziehen. So erreichen Sie Home Assistant von unterwegs über HTTPS. Die App
(früher Add-on) läuft unter Home Assistant OS und stammt vom Betreiber von ddnss.de, nicht vom Home-Assistant-Projekt.
Ausführliche Anleitung: [ddnss.de/docs/home-assistant-app](https://ddnss.de/docs/home-assistant-app).

### Einrichtung

1. Fügen Sie unter **Einstellungen** > **Apps** > **App installieren** > Menü (drei Punkte) > **Repositories** die
   Adresse `https://github.com/tiny-tools/ddnss-home-assistant-app` hinzu und installieren Sie die App
   „ddnss.de“.
2. Legen Sie auf [ddnss.de](https://ddnss.de) einen Host an, zum Beispiel `nas-zuhause.ddnss.de`.
3. Kopieren Sie im Control Center auf der Seite „Update-Zugangsdaten“ den Update-Key. Ihre Anmeldedaten der Website
   (E-Mail und Passwort) funktionieren hier nicht.
4. Tragen Sie Update-Key und Hostnamen in der Konfiguration der App ein und starten Sie die App. Das Protokoll zeigt
   jede Aktualisierung.

### Optionen

- `update_key`: der Update-Key. Gilt er nur für ausgewählte Hosts, müssen alle Hostnamen dazugehören.
- `hosts`: vollständige Hostnamen. `all` aktualisiert alle Hosts des Keys; für ein Zertifikat sind trotzdem die
  Namen nötig. `*.nas-zuhause.ddnss.de` nimmt einen Wildcard-Namen in das Zertifikat auf.
- `ipv4` (Standard `true`): setzt den A-Record auf die öffentliche IPv4-Adresse, über `ip4.ddnss.de`.
- `ipv6` (Standard `false`): setzt den AAAA-Record auf die öffentliche IPv6-Adresse des Home-Assistant-Hosts. Die
  App fragt die Adresse beim Supervisor ab und sendet sie als `ip6=` über IPv4; IPv6 im Docker-Netz des Supervisors
  ist dafür nicht nötig. Meldet der Supervisor keine öffentliche IPv6-Adresse, nutzt die App `ip6.ddnss.de` (dann ist
  `ha docker options --enable-ipv6=true` mit Neustart nötig). Die Firewall Ihres Routers muss Verbindungen zu dieser
  Adresse zulassen, bei einer FRITZ!Box über eine Portfreigabe für das Home-Assistant-Gerät mit aktiviertem IPv6.
- **DS-Lite** (keine öffentliche IPv4-Adresse, häufig bei Kabel- und Glasfaseranschlüssen): Von außen ist Home
  Assistant dann nur über IPv6 erreichbar. Stellen Sie `ipv4: false` und `ipv6: true` ein und schalten Sie im Control
  Center beim Host „Als A-Eintrag ausliefern“ aus. Die zugreifenden Geräte brauchen ebenfalls IPv6; Mobilfunknetze
  haben es meist, manche Hotel- und Firmen-WLANs nicht.
- `interval`: Sekunden zwischen zwei Aktualisierungen, mindestens und standardmäßig 300.
- `lets_encrypt.accept_terms`: schaltet Zertifikate ein; damit akzeptieren Sie das
  [Subscriber Agreement](https://letsencrypt.org/repository/) von Let's Encrypt. Die App prüft das Zertifikat alle
  12 Stunden und erneuert es 32 Tage vor Ablauf. Ist Let's Encrypt beim Start nicht erreichbar, versucht die App es
  stündlich erneut. Home Assistant liest das Zertifikat nur beim Start: Nach einer Erneuerung starten Sie Home
  Assistant innerhalb der 32 Tage bis zum Ablauf des alten Zertifikats neu (ein Neustart der App reicht nicht), oder
  Sie lassen das eine Automation erledigen, siehe unten.
- `lets_encrypt.staging`: nutzt die Test-Umgebung von Let's Encrypt. Browser vertrauen diesen Zertifikaten nicht.
- `lets_encrypt.algo`, `certfile`, `keyfile`: Schlüsselalgorithmus und Dateinamen in `/ssl`. Nur eine App darf diese
  Dateien schreiben. Die DuckDNS-App und die Let's-Encrypt-App nutzen dieselben Standardnamen und würden das
  Zertifikat dieser App überschreiben. Beenden Sie beim Wechsel von DuckDNS die DuckDNS-App oder schalten Sie dort
  Let's Encrypt aus.
- `api_domain` (ausgeblendet, unter „Nicht verwendete optionale Konfigurationsoptionen anzeigen“): zum Testen vor
  und nach Migrationen; belassen Sie den Wert bei `ddnss.de`. Erlaubt sind `ddnss.de` (Standard) und `host`: Mit
  `host` nimmt die App die Domain aus den Hostnamen und sendet ihre Anfragen an `ip4.<Domain>` und `ip6.<Domain>`.

Für Home Assistant tragen Sie in die `configuration.yaml` ein:

```yaml
http:
  ssl_certificate: /ssl/fullchain.pem
  ssl_key: /ssl/privkey.pem
```

Damit ein erneuertes Zertifikat ohne Ihr Zutun geladen wird, kann eine Automation Home Assistant regelmäßig neu
starten, zum Beispiel montags um 4 Uhr:

```yaml
automation:
  - alias: "Wöchentlicher Neustart für erneuerte Zertifikate"
    triggers:
      - trigger: time
        at: "04:00:00"
    conditions:
      - condition: time
        weekday: mon
    actions:
      - action: homeassistant.restart
```

**Wichtig:** Während ein Zertifikat ausgestellt wird, ersetzt die App alle TXT-Records der Hostnamen durch den
Challenge-Wert und löscht sie anschließend. Wenn Sie auf diesen Hosts eigene TXT-Records pflegen (zum Beispiel SPF),
nutzen Sie für das Zertifikat besser einen eigenen Host.

### Grenzen

Zwischen zwei Anfragen liegen mindestens 5 Sekunden. Lehnt ddnss.de eine Anfrage ab (HTTP 503: zu viele Anfragen;
"ucount": Tageslimit des einzigen Hosts erreicht; "disabled": Konto gesperrt) oder ist der Update-Key falsch, wartet
die App das doppelte Intervall und verdoppelt die Wartezeit bei jeder weiteren Ablehnung bis höchstens eine Stunde,
mindestens aber ein Intervall. Bei mehreren Hosts aktualisiert ddnss.de die übrigen trotz "ucount" weiter; die App
warnt dann nur und bleibt beim Intervall.
Der Update-Key erscheint nie im Protokoll.
