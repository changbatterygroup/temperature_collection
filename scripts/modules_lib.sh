# Helpers shared by the scripts in this folder. Source it, don't run it.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODULES_FILE="${MODULES_FILE:-$REPO_ROOT/modules.conf}"
FIRMWARE_DIR="$REPO_ROOT/firmware"

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "--- $*"; }
warn() { echo "WARNING: $*" >&2; }

# Print module rows (no comments, no blank lines).
module_rows() {
  awk '!/^[[:space:]]*#/ && NF' "$MODULES_FILE"
}

# module_field <hostname> <n>: print field n of that module's row (4 = whole label).
module_field() {
  module_rows | awk -v m="$1" -v n="$2" '
    $1 == m {
      if (n == 4) { s = ""; for (i = 4; i <= NF; i++) s = s (i > 4 ? " " : "") $i; print s }
      else print $n
      exit
    }'
}

module_exists() {
  [ -n "$(module_field "$1" 1)" ]
}

# Underscores aren't strictly valid in DNS names, but the existing modules
# (ESP8266_Lab, ...) use them and OTA and mDNS work fine with them.
valid_hostname() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9_-]{0,30}[A-Za-z0-9])?$ ]]
}

valid_ipv4() {
  [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
}

# set_module <hostname> <topic> <ip> [label]: add the row, or replace it in place.
# Comments and the order of other rows are kept.
set_module() {
  local host="$1" topic="$2" ip="$3" label="${4:-}"
  local row tmp
  row="$(printf '%-16s %-28s %-16s %s' "$host" "$topic" "$ip" "$label" | sed 's/[[:space:]]*$//')"
  tmp="$(mktemp "$MODULES_FILE.XXXXXX")"
  awk -v m="$host" -v row="$row" '
    !/^[[:space:]]*#/ && $1 == m { if (!done) print row; done = 1; next }
    { print }
    END { if (!done) print row }
  ' "$MODULES_FILE" > "$tmp"
  cat "$tmp" > "$MODULES_FILE" && rm -f "$tmp"
}

# What arduino-cli sees: "protocol<TAB>address<TAB>name<TAB>board" lines.
board_list() {
  python3 -I "$REPO_ROOT/scripts/board_list.py" "${1:-5s}"
}

# USB serial ports only: the Pi's own UARTs (/dev/ttyAMA*, /dev/ttyS*) are
# also listed by arduino-cli but are never a module.
usb_serial_ports() {
  board_list "${1:-2s}" | awk -F'\t' '$1 == "serial" && $2 ~ /^\/dev\/tty(USB|ACM)/ {print $2}'
}

# network_ip <hostname>: IP of a module advertising OTA under that name.
network_ip() {
  board_list | awk -F'\t' -v h="$1" '$1 == "network" && tolower($3) == tolower(h) {print $2; exit}'
}
