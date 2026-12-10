#!/usr/bin/env bash
# Show what's plugged in over USB and which modules are on the network
# (via arduino-cli board list), compared with modules.conf.
#
#   scripts/scan.sh [discovery timeout, default 5s]

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/modules_lib.sh"

info "Scanning (arduino-cli board list)..."
LIST="$(board_list "${1:-5s}")"

echo
echo "USB serial (modules you can flash with add_module.sh / make upload):"
usb="$(printf '%s\n' "$LIST" | awk -F'\t' '$1 == "serial" && $2 ~ /^\/dev\/tty(USB|ACM)/ {printf "  %-16s %s\n", $2, ($4 == "" ? "(board not identified, normal for NodeMCU clones)" : $4)}')"
if [ -n "$usb" ]; then echo "$usb"; else
  echo "  none. A plugged-in module should show as /dev/ttyUSB0. If it doesn't:"
  echo "    - try another cable (charge-only cables are common)"
  echo "    - run 'sudo dmesg -w' and replug; look for ch341 / cp210x attaching"
fi

echo
echo "On the network (running the firmware, OTA enabled):"
printf '  %-22s %-16s %s\n' HOSTNAME IP STATUS
seen=""
while IFS=$'\t' read -r proto addr name _; do
  [ "$proto" = network ] || continue
  seen+=" $name"
  conf_ip="$(module_field "$name" 3)"
  if ! module_exists "$name"; then
    status="not in modules.conf"
  elif [ "$conf_ip" = "$addr" ]; then
    status="ok"
  else
    status="IP is $conf_ip in modules.conf -> scripts/add_module.sh --no-flash $name"
  fi
  printf '  %-22s %-16s %s\n' "${name:-?}" "$addr" "$status"
done <<< "$LIST"

missing="$(module_rows | awk -v seen="$seen" 'BEGIN {n = split(seen, s, " "); for (i = 1; i <= n; i++) have[tolower(s[i])] = 1} !(tolower($1) in have) {printf "  %-22s %s\n", $1, $3}')"
if [ -n "$missing" ]; then
  echo
  echo "In modules.conf but not seen on the network (off, not flashed yet, or a missed mDNS reply: re-run):"
  echo "$missing"
fi
