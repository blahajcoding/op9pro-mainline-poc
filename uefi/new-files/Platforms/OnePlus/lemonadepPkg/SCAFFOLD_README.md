# lemonadepPkg — OnePlus 9 Pro (SM8350 / Lahaina) scaffold

Mechanically derived from `lemonadePkg` (OnePlus 9, `lemonade`). Same SoC (SM8350),
so `LahainaPkg` does all SoC-level work — this package is only the board delta.

**End goal:** boot Mu-Silicium UEFI to the shell, then launch DOOM as a UEFI app
(GOP framebuffer + volume buttons). ACPI / Windows / storage stability NOT required
for that, so those holes can stay empty.

## Done (mechanical)
- Package copied + renamed `lemonade*` → `lemonadep*`
- New `PLATFORM_GUID` (852438DA-FB03-4EE1-8F2D-1B3DB2575C03)
- `DeviceBuild.py`: PackagesSupported / Scopes / dsc path / names → lemonadep
- SMBIOS strings → "9 Pro"
- `Include/*.inc`: 167 `Binaries/lemonade/...` refs → `Binaries/lemonadep/...`
- `Resources/Configs/lemonadep.toml` created

## Holes — all fed by the 9 Pro's OWN firmware dump (grep `TODO(lemonadep)`)
Inputs you produce on-device:
- `xbl_a` partition  → run through [UEFIReader](https://github.com/WOA-Project/UEFIReader) → `out/`
- `/sys/firmware/fdt` → `dtc -I dtb -O dts` → `lemonadep.dts`

Then fill:
1. **`Binaries/lemonadep/`** ← UEFIReader `out/` (the proprietary Qcom DXE drivers).
   Run `Binaries/CleanUp.sh` once. **Build can't link without this.**
2. **`Library/MemoryMapLib/MemoryMapLib.c`** ← transcribe `uefiplat.cfg [MemoryMap]`.
   (currently lemonade's table as reference; wrong rows = pre-shell hang)
3. **`Library/ConfigurationMapLib/ConfigurationMapLib.c`** ← `uefiplat.cfg [ConfigParameters]`
   (numeric only). Lowest risk.
4. **`Include/APRIORI.inc` + `DXE.inc`** ← confirm driver ORDER against the 9 Pro xbl in
   UEFITool (lemonade order is a strong starting guess; wrong order = early hang).
5. **`lemonadep.dsc`** framebuffer W/H/depth ← cont_splash geometry from `lemonadep.dts`.
   Plus verify SystemMemoryBase / StackBase / SchedulerInterfaceAddr.
6. **`Resources/DTBs/lemonadep.dtb`** ← the dumped DTB (build appends it to the boot image).
7. **`lemonadep.toml`** fd_base/fd_size ← "UEFI FD" region of uefiplat.cfg.
8. **`Include/ACPI.inc`** — leave EMPTY (only needed for full Windows/Linux, not DOOM).

## Build
```
python build_uefi.py -d lemonadep -r DEBUG
```
Produces `Mu-lemonadep-0.img` → `fastboot boot Mu-lemonadep-0.img` (boot, don't flash — recoverable).
