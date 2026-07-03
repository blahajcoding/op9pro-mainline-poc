#!/bin/sh
# uefifun: crash-proof kernel log capture. dmesg -w with an fsync after
# every line so the tail survives a hard reset. Overhead is negligible
# at normal log rates; during an IRQ storm we want exactly this.
LOG=/var/log/dmesg-live.log
echo "---DMESG-SYNC-START-$(date +%s)---" >> "$LOG"
dmesg -w | while IFS= read -r line; do
	printf '%s\n' "$line" >> "$LOG"
	sync
done
