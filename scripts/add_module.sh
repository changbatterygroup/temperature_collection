#!/usr/bin/env bash
# Add a sensor module (or re-find an existing one) and check it is on the network.
#
#   scripts/add_module.sh [options] <hostname> [topic] [label]
#
# Steps:
#   1. add/update the module's row in modules.conf
#   2. flash it over USB             (skip with --no-flash)
#   3. read its IP from the serial port, or find it over mDNS
#   4. ping it, and wait for the server to log a reading on its topic
#   5. save the IP in modules.conf and regenerate the telegraf ping config
#
# Options:
#   -p, --port PORT    serial port (default: the one USB serial port arduino-cli finds)
#   --no-flash         don't flash; just find the IP and check the module
#   --log FILE         PublishDataServer log to watch for the module's readings
#                      (default $SERVER_LOG, else $SENSOR_LOG_DIR/PublishDataServer.log,
#                      else <repo>/logs/PublishDataServer.log)
#   --timeout SECS     how long to wait for the IP, and for a reading (default 75)
#
# Examples:
#   scripts/add_module.sh test1 test/test1
#   scripts/add_module.sh --no-flash lab        # lab's IP changed, find it again

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/modules_lib.sh"

PORT=""
FLASH=1
TIMEOUT=75
LOG_FILE="${SERVER_LOG:-${SENSOR_LOG_DIR:-$REPO_ROOT/logs}/PublishDataServer.log}"

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -p|--port)  PORT="$2"; shift 2 ;;
    --no-flash) FLASH=0; shift ;;
    --log)      LOG_FILE="$2"; shift 2 ;;
    --timeout)  TIMEOUT="$2"; shift 2 ;;
    -h|--help)  usage 0 ;;
    -*)         echo "Unknown option: $1" >&2; usage 1 ;;
    *)          ARGS+=("$1"); shift ;;
  esac
done
[ ${#ARGS[@]} -ge 1 ] || usage 1

HOST="${ARGS[0]}"
TOPIC="${ARGS[1]:-}"
LABEL="${ARGS[*]:2}"

[ -f "$MODULES_FILE" ] || die "$MODULES_FILE not found"
valid_hostname "$HOST" || die "'$HOST' is not a valid hostname (letters, digits, - and _; max 32 chars)"

# --- 1. modules.conf row -----------------------------------------------------
OLD_IP="-"
if module_exists "$HOST"; then
  OLD_TOPIC="$(module_field "$HOST" 2)"
  OLD_IP="$(module_field "$HOST" 3)"
  [ -n "$LABEL" ] || LABEL="$(module_field "$HOST" 4)"
  if [ -z "$TOPIC" ]; then
    TOPIC="$OLD_TOPIC"
  elif [ "$TOPIC" != "$OLD_TOPIC" ]; then
    warn "$HOST's topic changes from '$OLD_TOPIC' to '$TOPIC'"
  fi
else
  [ -n "$TOPIC" ] || die "$HOST is a new module: give its MQTT topic, e.g. $0 $HOST lab/$HOST"
fi
[[ "$TOPIC" =~ ^[^[:space:]#+]+$ ]] || die "topic '$TOPIC' must have no spaces or MQTT wildcards"

set_module "$HOST" "$TOPIC" "$OLD_IP" "$LABEL"
info "modules.conf: $HOST -> topic $TOPIC"

# --- 2. flash over USB ---------------------------------------------------------
if [ "$FLASH" = 1 ]; then
  if [ -z "$PORT" ]; then
    mapfile -t USB_PORTS < <(usb_serial_ports)
    case ${#USB_PORTS[@]} in
      1) PORT="${USB_PORTS[0]}"; info "Found the module on $PORT" ;;
      0) die "No module found on USB (arduino-cli board list shows no /dev/ttyUSB* or /dev/ttyACM*).
       - Is the cable a data cable? Charge-only cables are common; try another.
       - Run 'sudo dmesg -w' and replug: you should see ch341 or cp210x attach to ttyUSB0.
       - Already flashed and on WiFi? Use --no-flash." ;;
      *) die "More than one USB serial port: ${USB_PORTS[*]}. Unplug the extras or pass -p PORT" ;;
    esac
  fi
  [ -e "$PORT" ] || die "$PORT not found. Plug the module in, pass -p PORT, or use --no-flash"
  info "Flashing $HOST over USB ($PORT)"
  make -C "$FIRMWARE_DIR" --no-print-directory upload MODULE="$HOST" PORT="$PORT"
fi

# --- 3. find the IP ------------------------------------------------------------
SERIAL_SEEN="$(mktemp)"
trap 'rm -f "$SERIAL_SEEN"' EXIT

ip_from_serial() {
  local line deadline=$((SECONDS + TIMEOUT))
  # clocal: don't wait for a modem carrier signal, which a NodeMCU never sends.
  stty -F "$PORT" 115200 cs8 -cstopb -parenb raw -echo clocal 2>/dev/null || return 1
  info "Waiting up to ${TIMEOUT}s for the module to report its IP on $PORT" >&2
  # The firmware prints "Local IP Address: x.x.x.x" at boot and every 30s,
  # and "WiFi FAILED" if it can't join the network within 30s.
  while [ $SECONDS -lt $deadline ]; do
    IFS= read -r -t $((deadline - SECONDS)) line || continue
    line="${line//$'\r'/}"
    printf '%s\n' "$line" >> "$SERIAL_SEEN"
    if [[ "$line" == *"WiFi FAILED"* ]]; then
      echo "FAILED"
      return 0
    fi
    if [[ "$line" =~ Local\ IP\ Address:\ ([0-9.]+) ]]; then
      echo "${BASH_REMATCH[1]}"
      return 0
    fi
  done < "$PORT"
  return 1
}

ip_from_network() {
  # Modules running the firmware advertise OTA over mDNS under their hostname;
  # arduino-cli board list shows them as network ports.
  info "Looking for $HOST on the network (arduino-cli board list)" >&2
  network_ip "$HOST" | grep . || return 1
}

IP=""
if [ -n "$PORT" ] && [ -e "$PORT" ]; then
  IP="$(ip_from_serial || true)"
  if [ "$IP" = "FAILED" ]; then
    die "$HOST could not join WiFi. Check WIFI_SSID/WIFI_PASS in firmware/secrets.mk (it keeps retrying every ~30s)"
  fi
  if [ -z "$IP" ]; then
    if [ -s "$SERIAL_SEEN" ]; then
      warn "No IP seen on $PORT. Last lines the module printed:"
      tail -n 15 "$SERIAL_SEEN" | cat -v | sed 's/^/    | /' >&2
      echo "    (repeated 'Booting...' or 'rst cause' = the module keeps resetting, often a power problem)" >&2
    else
      warn "No IP seen on $PORT, and the module printed nothing at all in ${TIMEOUT}s"
    fi
  fi
fi
[ -n "$IP" ] || IP="$(ip_from_network || true)"
[ -n "$IP" ] || die "Could not find $HOST's IP over serial or on the network. Run scripts/scan.sh to see what's out there, or 'make -C firmware monitor' and watch it boot"
valid_ipv4 "$IP" || die "Got '$IP', which is not an IPv4 address"
info "$HOST is at $IP"

# --- 4. check it is on the network ----------------------------------------------
info "Pinging $IP"
ping -c 3 -W 2 "$IP" >/dev/null || die "$HOST reported $IP but does not answer pings from this machine"
info "Ping OK"

if [ -f "$LOG_FILE" ]; then
  info "Waiting up to ${TIMEOUT}s for the server to publish a reading on '$TOPIC' ($LOG_FILE)"
  exec {LOGFD}< <(timeout "$TIMEOUT" tail -n0 -F "$LOG_FILE" 2>/dev/null)
  TAIL_PID=$!
  if grep -m1 -qF "Published to '$TOPIC'" <&"$LOGFD"; then
    info "Server published a reading from $HOST"
  else
    warn "No reading from $HOST in ${TIMEOUT}s. Check SERVER_IP/API_KEY in secrets.mk, that PublishDataServer is running, and the broker (the server buffers when it's down)"
  fi
  kill "$TAIL_PID" 2>/dev/null || true
  exec {LOGFD}<&-
else
  warn "Server log $LOG_FILE not found, skipping the data check. Pass --log /path/to/PublishDataServer.log"
fi

# --- 5. save ---------------------------------------------------------------------
DUP="$(module_rows | awk -v h="$HOST" -v ip="$IP" '$1 != h && $3 == ip {print $1}')"
[ -z "$DUP" ] || warn "$IP is also listed for: $DUP. One of them has moved; re-run with --no-flash for it"

set_module "$HOST" "$TOPIC" "$IP" "$LABEL"
info "Saved $HOST $IP in modules.conf"
[ "$OLD_IP" = "-" ] || [ "$OLD_IP" = "$IP" ] || warn "$HOST's IP changed from $OLD_IP to $IP"

"$REPO_ROOT/scripts/gen_telegraf.sh"
"$REPO_ROOT/scripts/gen_rsyslog.sh"

cat <<EOF

Done. Next:
  - Reserve $IP for $HOST in the router's DHCP settings, so it keeps this IP.
  - Restart telegraf to start ping monitoring:  (cd docker && docker compose up -d --build telegraf)
  - Install the syslog rule so its logs land in $HOST.log:  scripts/gen_rsyslog.sh --install
  - Commit modules.conf and docker/telegraf/config/sensors.conf.
EOF
