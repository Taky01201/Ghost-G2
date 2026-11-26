#!/bin/bash
# Pull Ghost OS's log file from the iPhone (via the Windows Apple Devices relay).
# xtool installs the app as XTL-<team id>.<bundle id>; dev-signed apps allow container access.
export USBMUXD_SOCKET_ADDRESS="$(ip route list default | awk '{print $3}'):27015"
id="XTL-8T6ZQNBGKQ.com.taky.ghostos"
out="${1:-/tmp/ghost-log}"
mkdir -p "$out" && cd "$out" || exit 1
afcclient --container "$id" ls /Documents
rm -f ghost-log.txt settings.json   # afcclient does not overwrite existing files
afcclient --container "$id" get /Documents/settings.json settings.json && cat settings.json
afcclient --container "$id" get /Documents/ghost-log.txt ghost-log.txt && wc -l ghost-log.txt
