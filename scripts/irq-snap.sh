#!/bin/sh
# uefifun: snapshot /proc/interrupts to disk 5x/sec with fsync, so after a
# cable-event crash we can see which IRQ counter exploded in the last
# snapshots before death.
LOG=/var/log/irq-snap.log
echo "===IRQ-SNAP-START-$(date +%s)===" >> "$LOG"
while :; do
	{
		echo "@@@ $(cat /proc/uptime)"
		cat /proc/interrupts
	} >> "$LOG"
	sync
	sleep 0.2
done
