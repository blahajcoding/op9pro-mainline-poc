# Mu-Silicium UEFI — OnePlus 9 Pro (`lemonadep`)

The firmware half of the port. These are the changes that turn upstream
[Project-Silicium/Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium)
into a bootloader that loads a **mainline Linux kernel off the UFS ESP** on the
OnePlus 9 Pro (SM8350 / Lahaina), plus the new device package for the board.

Split in two parts:

- **`patches/`** — diffs against shared Silicium files (apply to an upstream checkout)
- **`new-files/`** — whole new files (the device package + a debug driver), copied
  into the tree at the same relative paths

> No proprietary firmware is included. The device package has empty `Binaries/`
> holes that you fill from your own device's `xbl_a` dump — see
> `new-files/Platforms/OnePlus/lemonadepPkg/SCAFFOLD_README.md`.

## Patches

Apply on an upstream Mu-Silicium checkout (`git apply` from repo root):

| # | Patch | What |
|---|-------|------|
| 0001 | boot Linux from UFS ESP | `PlatformBootManager` gains a launcher that opens the ESP `SimpleFileSystem`, loads `\EFI\LINUX\Image`, and hands it the kernel cmdline (`dtb=…lemonadep.dtb`, `pmos_root=/dev/sda20`) via `LoadOptions`. This is what makes the phone boot a real kernel instead of the Android boot image. |
| 0002 | EL2-aware ESR crash reporting | SEC exception handler reads `esr_el2`/`esr_el1` depending on current EL, so early pre-DXE hangs print a decodable syndrome instead of nothing. Bring-up forensics. |
| 0003 | BootShim DOOM RAM payload | `BootShim.S` + `Makefile` + `build_uefi.py` gain an optional second payload copied to a fixed RAM address (`--doom-path`), for the DOOM-on-UEFI stunt that preceded the Linux work. |
| 0004 | enable Dwc3 debug DXE | Adds the new `Dwc3DebugDxe` driver (below) to the platform `.dsc.inc`. |

```sh
cd Mu-Silicium/
for p in /path/to/uefi/patches/*.patch; do git apply "$p"; done
```

## New files

Copy into the checkout preserving paths (`cp -r new-files/* Mu-Silicium/`):

- **`Platforms/OnePlus/lemonadepPkg/`** — the OnePlus 9 Pro device package.
  Mechanically derived from the OnePlus 9 (`lemonadePkg`) — same SoC, so
  `LahainaPkg` does the SoC work and this is only the board delta: memory map,
  config map, SMBIOS strings, FD/framebuffer geometry, driver apriori order.
  `SCAFFOLD_README.md` inside documents exactly which holes you fill from your
  own firmware dump and how.
- **`SiliciumPkg/Drivers/Dwc3DebugDxe/`** — small DXE driver that pokes the dwc3
  USB controller into a debuggable state early (paired with the kernel-side
  `console=ttyGS0` gadget console).
- **`Resources/Configs/lemonadep.toml`** — boot-shim / FD / boot-image geometry
  for the build script.
- **`Resources/dump_lemonadep.sh`** — on-device helper to pull the `xbl_a`
  partition and live FDT you need to fill the package holes.

## Build & boot

```sh
python build_uefi.py -d lemonadep -r DEBUG
fastboot boot Mu-lemonadep-0.img      # boot, never flash — keeps the device recoverable
```

The produced image chainloads as: UEFI → (patch 0001) → mainline Linux from the
ESP → postmarketOS. See the [repo root README](../README.md) for the kernel side.

## What's excluded

Deliberately **not** here: the `BootLogo.bmp` change (cosmetic), any populated
`Binaries/` (proprietary Qualcomm DXE drivers), device firmware, and built
images. Everything shipped is original source under the upstream project's terms.
