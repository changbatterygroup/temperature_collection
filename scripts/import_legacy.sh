#!/usr/bin/env bash
# One-time migration from the old layout (one ESP8266_<Name>/ folder with its
# own credentials.mk per module) to firmware/secrets.mk + modules.conf.
#
#   scripts/import_legacy.sh <old repo dir>
#   e.g. scripts/import_legacy.sh /home/changlab/Arduino/temperature_collection
#
# - Shared values (WIFI_SSID, WIFI_PASS, OTA_PASSWORD, SERVER_IP, API_KEY) go
#   to firmware/secrets.mk, taken from the first module.
# - If another module has a different value for one of them, that value goes
#   to firmware/secrets.<hostname>.mk, so OTA keeps working for it.
# - OTA_HOSTNAME, TOPIC and LOCAL_ESP_IP become its row in modules.conf, with
#   the label "<Name> Sensor" (matches the old telegraf device_name).
# Nothing in the old folders is changed. Existing secrets files are not overwritten.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/modules_lib.sh"

OLD="${1:-}"
[ -n "$OLD" ] && [ -d "$OLD" ] || { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

SHARED=(WIFI_SSID WIFI_PASS OTA_PASSWORD SERVER_IP API_KEY)
SECRETS="$FIRMWARE_DIR/secrets.mk"

# Print VAR=value lines for a credentials.mk, as make itself expands them.
# (--eval is read before the file, so the printing happens in the recipe,
# which make expands only after parsing everything.)
read_mk() {
  local vars="${SHARED[*]} OTA_HOSTNAME TOPIC LOCAL_ESP_IP"
  make -s -f "$1" --eval "__print: ; @: \$(foreach v,$vars,\$(info \$(v)=\$(\$(v))))" __print
}

mapfile -t FILES < <(find "$OLD" -maxdepth 2 -path "$OLD/ESP8266_*/credentials.mk" | sort)
[ ${#FILES[@]} -gt 0 ] || die "No ESP8266_*/credentials.mk under $OLD"

declare -A BASE=()
WRITE_BASE=1
if [ -f "$SECRETS" ]; then
  warn "$SECRETS exists; leaving it alone and comparing against it"
  WRITE_BASE=0
  while IFS='=' read -r k v; do BASE[$k]="$v"; done < <(read_mk "$SECRETS")
fi

for f in "${FILES[@]}"; do
  name="$(basename "$(dirname "$f")")"; name="${name#ESP8266_}"
  declare -A VAL=()
  while IFS='=' read -r k v; do VAL[$k]="$v"; done < <(read_mk "$f")

  host="${VAL[OTA_HOSTNAME]}"; topic="${VAL[TOPIC]}"; ip="${VAL[LOCAL_ESP_IP]:--}"
  [ -n "$host" ] && [ -n "$topic" ] || { warn "$f: OTA_HOSTNAME or TOPIC missing, skipped"; unset VAL; continue; }
  valid_hostname "$host" || warn "$f: hostname '$host' has characters mDNS may not like"

  # The first module's shared values become secrets.mk.
  if [ ${#BASE[@]} -eq 0 ]; then
    for k in "${SHARED[@]}"; do BASE[$k]="${VAL[$k]}"; done
    if [ "$WRITE_BASE" = 1 ]; then
      {
        echo "# Imported from $f by scripts/import_legacy.sh"
        for k in "${SHARED[@]}"; do printf '%-12s := %s\n' "$k" "${VAL[$k]}"; done
      } > "$SECRETS"
      chmod 600 "$SECRETS"
      info "Wrote ${SECRETS#$REPO_ROOT/} (from $name)"
    fi
  fi

  # Anything that differs from the shared values becomes a per-module override.
  over=""
  for k in "${SHARED[@]}"; do
    [ "${VAL[$k]}" = "${BASE[$k]}" ] || over+="$(printf '%-12s := %s' "$k" "${VAL[$k]}")"$'\n'
  done
  if [ -n "$over" ]; then
    ofile="$FIRMWARE_DIR/secrets.$host.mk"
    if [ -f "$ofile" ]; then
      warn "$host differs from secrets.mk but ${ofile#$REPO_ROOT/} exists; left alone"
    else
      printf '# %s overrides for %s, imported from %s\n%s' "$host" "$name" "$f" "$over" > "$ofile"
      chmod 600 "$ofile"
      warn "$host uses different $(printf '%s' "$over" | awk '{printf "%s ", $1}')-> wrote ${ofile#$REPO_ROOT/}"
    fi
  fi

  set_module "$host" "$topic" "$ip" "$name Sensor"
  info "modules.conf: $host  $topic  $ip"
  unset VAL
done

"$REPO_ROOT/scripts/gen_telegraf.sh"
"$REPO_ROOT/scripts/gen_rsyslog.sh"
echo
make -s -C "$FIRMWARE_DIR" list
