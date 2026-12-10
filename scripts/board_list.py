#!/usr/bin/env python3
"""Print what `arduino-cli board list` sees, one tab-separated line per port:

    protocol  address  name  board

protocol: serial or network
address:  /dev/ttyUSB0, or an IP for a module advertising OTA over mDNS
name:     for network ports, the module's OTA hostname (empty for serial)
board:    the board arduino-cli matched, if any

Handles both JSON shapes arduino-cli has used (a bare list, and
{"detected_ports": [...]}).
"""
import json
import subprocess
import sys

timeout = sys.argv[1] if len(sys.argv) > 1 else "5s"
try:
    out = subprocess.run(
        ["arduino-cli", "board", "list", "--discovery-timeout", timeout, "--format", "json"],
        capture_output=True, text=True, timeout=120, check=True,
    ).stdout
except FileNotFoundError:
    sys.exit("arduino-cli not found")
except subprocess.CalledProcessError as e:
    sys.exit(f"arduino-cli board list failed: {e.stderr.strip()}")

data = json.loads(out or "null")
items = data.get("detected_ports", []) if isinstance(data, dict) else (data or [])

for item in items:
    port = item.get("port", item)
    proto = port.get("protocol", "")
    addr = port.get("address", "")
    props = port.get("properties") or {}
    name = ""
    if proto == "network":
        # mdns-discovery labels network ports "<instance name> at <ip>"
        label = port.get("label", "")
        if " at " in label:
            name = label.rsplit(" at ", 1)[0]
        elif props.get("hostname"):
            name = props["hostname"].rstrip(".")
            if name.endswith(".local"):
                name = name[: -len(".local")]
    boards = item.get("matching_boards") or item.get("boards") or []
    board = boards[0].get("name", "") if boards else ""
    print("\t".join([proto, addr, name, board]))
