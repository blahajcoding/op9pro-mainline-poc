#!/usr/bin/env bash
#
# dump_lemonadep.sh — pull the OnePlus 9 Pro firmware inputs Mu-Silicium needs.
# Runs on the HOST (uses adb). Requires a uid-0 adb shell (adb root OR Magisk su).
#
# Produces, under ./_dump/lemonadep/ :
#   xbl_<slot>.img   -> feed to UEFIReader  -> Binaries/lemonadep/  + out/uefiplat.cfg
#   lemonadep.fdt    -> the raw device tree blob
#   lemonadep.dts    -> decompiled (if `dtc` is installed on host)
#
set -euo pipefail

OUT="./_dump/lemonadep"
mkdir -p "$OUT"

echo "==> Checking adb device + root"
adb get-state >/dev/null || { echo "No adb device. Plug in / authorize."; exit 1; }
ID="$(adb shell id 2>/dev/null || true)"
echo "    id: $ID"

# Decide how to get a root shell: direct (adbd is root) vs `su -c` (Magisk).
if echo "$ID" | grep -q 'uid=0'; then
  RUN() { adb exec-out "$@"; }                  # adbd already root
  echo "    -> adbd is root; using direct exec-out"
elif adb shell 'su -c id' 2>/dev/null | grep -q 'uid=0'; then
  RUN() { adb exec-out su -c "$*"; }            # Magisk su
  echo "    -> using 'su -c' (Magisk)"
else
  echo "Not root. Enable 'adb root' (userdebug) or grant Magisk su, then retry."
  exit 1
fi

echo "==> Detecting active slot"
SLOT="$(adb shell getprop ro.boot.slot_suffix 2>/dev/null | tr -d '\r')"
echo "    slot_suffix: '${SLOT:-<none/non-A-B>}'"
XBL="xbl${SLOT}"

echo "==> Confirming partition exists: /dev/block/by-name/$XBL"
RUN "ls -l /dev/block/by-name/$XBL" || {
  echo "Partition not found. Available xbl* partitions:"
  RUN "ls /dev/block/by-name/ | grep -i xbl" || true
  exit 1
}

echo "==> Dumping $XBL  (binary-safe via exec-out)"
RUN "dd if=/dev/block/by-name/$XBL" > "$OUT/${XBL}.img"
echo "    wrote $OUT/${XBL}.img ($(wc -c < "$OUT/${XBL}.img") bytes)"

echo "==> Pulling device tree (/sys/firmware/fdt)"
RUN "cat /sys/firmware/fdt" > "$OUT/lemonadep.fdt"
echo "    wrote $OUT/lemonadep.fdt ($(wc -c < "$OUT/lemonadep.fdt") bytes)"

if command -v dtc >/dev/null 2>&1; then
  echo "==> Decompiling fdt -> lemonadep.dts"
  dtc -I dtb -O dts -o "$OUT/lemonadep.dts" "$OUT/lemonadep.fdt" 2>/dev/null \
    && echo "    wrote $OUT/lemonadep.dts" \
    || echo "    (dtc failed — fdt may need a different parser; the .fdt is still good)"
else
  echo "==> 'dtc' not on host — skipping .dts decompile (install device-tree-compiler)"
fi

cat <<EOF

Done. Next:
  1. UEFIReader $OUT/${XBL}.img out      # -> populate Binaries/lemonadep/, read out/uefiplat.cfg
  2. cp $OUT/lemonadep.fdt Resources/DTBs/lemonadep.dtb   # (or use lemonadep.dts)
  3. Fill the TODO(lemonadep) holes (see lemonadepPkg/SCAFFOLD_README.md)
EOF
