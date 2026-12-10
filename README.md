# temperature_collection
This is where all the code related to temperature collection on the raspberry pi will be held.

## Layout

| Path | What it is |
|---|---|
| `firmware/` | The one ESP8266 sketch and makefile, shared by every sensor module |
| `firmware/secrets.mk` | Shared secrets (gitignored). Copy from `secrets.mk.example` |
| `firmware/secrets.<hostname>.mk` | Optional per-module overrides of a shared secret (gitignored) |
| `modules.conf` | One line per module: hostname, MQTT topic, IP, label. No secrets |
| `scripts/` | `add_module.sh`, `scan.sh`, `gen_telegraf.sh`, `gen_rsyslog.sh`, `import_legacy.sh` |
| `Server/` | Flask server the modules POST to; publishes to MQTT |
| `docker/` | Telegraf, pinging every module and writing the stats to InfluxDB |

## First-time setup (migrating from the old `ESP8266_*` folders)

```bash
scripts/import_legacy.sh /home/changlab/Arduino/temperature_collection
```
This reads each old `ESP8266_*/credentials.mk` and writes `firmware/secrets.mk`, rows in `modules.conf` and the telegraf ping config. The old folders aren't touched. Then check the result with `make -C firmware list` and commit `modules.conf` and `docker/telegraf/config/sensors.conf`.

Without old folders: `cp firmware/secrets.mk.example firmware/secrets.mk` and fill it in.

## Adding a new module

Needs `arduino-cli` (with the esp8266 core) and `python3`.

`scripts/scan.sh` shows what's plugged in over USB and every module on the network (from `arduino-cli board list`), and flags modules missing from `modules.conf` or whose IP changed.

1. Plug the module into the Pi over USB. `scripts/scan.sh` should list it as `/dev/ttyUSB0`.
2. Run:
   ```bash
   scripts/add_module.sh <hostname> <mqtt/topic> [label]
   # e.g. scripts/add_module.sh vigor2 gloveboxes/vigor2 "Vigor 2 Sensor"
   ```
   This adds the module to `modules.conf`, flashes it, reads its IP from the serial port (or mDNS), pings it, waits for the server to publish a reading on its topic, saves the IP and regenerates the telegraf config.
   The USB port is found automatically (pass `-p PORT` if several are plugged in). Set `SENSOR_LOG_DIR` (see Logs) if the server runs from a different checkout.
3. Reserve the IP for the module in the router's DHCP settings.
4. `cd docker && docker compose up -d --build telegraf`
5. `scripts/gen_rsyslog.sh --install`, so its syslog lines go to `logs/<hostname>.log`.
6. Commit `modules.conf` and `docker/telegraf/config/sensors.conf`.

If a module's IP changes (`scan.sh` will say so): `scripts/add_module.sh --no-flash <hostname>` finds it again on the network.

## Updating firmware

```bash
make -C firmware upload-ota MODULE=<hostname>   # one module over WiFi
make -C firmware upload-ota-all                 # every module with an IP
make -C firmware upload MODULE=<hostname>       # over USB
make -C firmware monitor                        # serial monitor
make -C firmware help
```

If a module can't join WiFi within 30 seconds of booting, it prints `WiFi FAILED` on serial and restarts.

## Logs

- Each module sends only boot messages, OTA start/end and **errors** to syslog. That includes failed HTTP posts such as 401 (bad API key) and 503 (server buffering because the broker is down). Routine "payload sent" lines go to serial only (`make -C firmware monitor`). A reading that got through already shows in `PublishDataServer.log`.
- rsyslog writes each module's lines to `logs/<hostname>.log`. The rule is generated from `modules.conf`. After adding a module, run `scripts/gen_rsyslog.sh --install` (needs sudo). It backs up `/etc/rsyslog.d/50-temps.conf`, checks the new config, and restarts rsyslog.
- Set `SENSOR_LOG_DIR` if the logs live outside `<repo>/logs`, e.g. while testing from a second checkout:
  `export SENSOR_LOG_DIR=/home/changlab/Arduino/temperature_collection/logs`

## Notes

- Telegraf won't start if `sensors.conf` has no modules in it (no inputs), so add at least one module before you rebuild it.
- The ping stats carry a `device_name` tag (the label) and a `module` tag (the hostname).
