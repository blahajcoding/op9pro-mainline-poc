# 🐧 OnePlus 9 Pro - booting mainline Linux on Mu-Silicium

Running **mainline Linux 6.7-rc3** on the OnePlus 9 Pro (`lemonadep`, Qualcomm SM8350 / Snapdragon 888), booted via a [Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium) UEFI port that was modified to boot with Mu-Silicium, with a **Phosh** desktop, a **working touchscreen**, and **Adreno 660 3D acceleration** — no Android userspace anywhere in the stack.

This repo is the *portable* part of that work: the kernel patches and the phone-side helper scripts. It deliberately contains **no proprietary firmware, bootloader images, or vendor blobs** — only original code.

> Status: **proof of concept.** Boots, runs a desktop, touch works, GPU renders. Several things are partial or broken (see [Known issues](#known-issues)). This is a snapshot of an active bring-up, not a daily driver.

> **Note from Juniper**: while this is "booting off of mainline Linux", we used the kernel from https://gitlab.com/sm8350-mainline/linux.git and that repo hasn't been updated since **2023**! We haven't tried upbringing the kernel to the latest mainline version yet, so the results could be dramatically different. This experiment was to prove that Linux boot works for lemonade on Mu-Silicium, so nothing huge to expect

## The boot chain

```
fastboot boot Mu-lemonadep.img            # never flashed — always booted
  └─ Mu-Silicium UEFI
       └─ Linux 6.7-rc3 EFI-stub kernel + lemonadep.dtb   (from ESP on UFS)
            └─ initramfs → switch_root → postmarketOS / systemd
                 └─ greetd → Phosh (Wayland, simpledrm scanout, freedreno GPU)
```

## What has been done

- **Mainline kernel from UFS** via the UEFI EFI-stub loader
- **Full 8 GB RAM** (fixed via the UEFI memory map, not DT `/memory`)
- **postmarketOS + systemd userspace**, ssh over USB gadget
- **Touchscreen** — Synaptics S3908 (TCM oncell)
- **Adreno 660** — `msm` + `freedreno`, `/dev/dri/card1`, hardware compositing

## Status
**General**

- ✅ Flashing
- ✅ USB networking
- ⚠️ Battery

**Multimedia**

- ⚠️ 3D acceleration
- ❌ Audio
- ❌ Camera

**Connectivity**

- ❌ Wi-Fi
- ❌ Bluetooth
- ❓ GPS
- ❓ NFC

**Modem**

- ❓ Calls
- ❓ SMS
- ❌ Mobile Data
- ❌ USB OTG

## The interesting bug: EGPIO

The headline discovery. The touchscreen's 1.8 V enable line (`gpio197`) simply would not assert — the pad was stuck low no matter what the TLMM output driver wrote, so the touch controller never powered on and clamped the I²C bus.

Root cause: on the SM8350, TLMM pads in the LPASS island range carry two extra control bits — `egpio_present` (bit 11, read only) and `egpio_enable` (bit 12). When bit 12 is clear the pad is **owned by the audio DSP island**, and apps-side TLMM writes are silently ignored. Mainline `pinctrl-sm8350.c` had *no* egpio support at all, so these pads were unreachable.

The fix (`patches/0001`) adds the same egpio plumbing the SM8450 driver already has: declare `egpio_enable`/`egpio_present` in the pin group macro and set `egpio_func` in the SoC data. `pinctrl-msm` then claims the pad for the apps processor on any function select. Touch powered on the instant this landed — and it also fixed a *blank screen* bug, because the failing touch probe had been tearing down the shared panel VDDIO rail (`pm8350c_l12`) on its way out.

This one is plausibly upstreamable.

## Patches

Apply on top of mainline commit `0ded4eba2dab` (`for-next`-era 6.7-rc3, the sm8350-mainline tree). Each is an independent `git diff -p1`:

| # | Patch | What |
|---|-------|------|
| 0001 | `pinctrl-sm8350` egpio | Adds egpio claiming so island-owned pads (touch enables) work |
| 0002 | `synaptics_tcm_oncell` report format | Handles the lemonadep firmware's report layout (reverse-engineered from live frames) |
| 0003 | `drm/msm` headless adreno | Registers the DRM component master + fixes IOMMU detection so the GPU binds with **no display node** (we scan out via simpledrm) |
| 0004 | `drm/simpledrm` 64-bit DMA | Wide DMA mask so PRIME-imported GPU buffers above 4 GiB don't thrash swiotlb |
| 0005 | `arm64` dts lemonadep | Bit-banged i²c touch, S3908 node, and the enabled GPU/GMU/SMMU |

```sh
cd linux/
for p in /path/to/patches/*.patch; do git apply "$p"; done
```

The `drm/msm` headless work (0003) is the other genuinely novel bit: mainline `msm` assumes a display controller registers the component master. With only the GPU enabled and the firmware framebuffer driving the panel, nothing did — so the Adreno component bound but never came up. The patch registers a headless master when no MDSS node is live, and teaches `msm_use_mmu()` to consult the GPU's own DT `iommus` instead of falling into the tiny VRAM-carveout path (which died with `-ENOSPC`).

## UEFI firmware

The firmware half — patches + a new device package for [Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium) that boot a mainline kernel off the UFS ESP — lives in [`uefi/`](uefi/). See [`uefi/README.md`](uefi/README.md). (No proprietary Qualcomm blobs; the device package ships with `Binaries/` holes you fill from your own firmware dump.)

## Scripts

Phone-side helpers used during bring-up (`scripts/`):

- `usb-gadget-kick.service` — soft-connect cycle to recover the dwc3 gadget after UEFI leaves it dirty, then bring up the `usb0` link
- `no-deep-idle.service` — disables CPU power-collapse idle + caps cpufreq, used while bisecting a stability issue
- `dmesg-sync-log.sh` / `irq-snap.sh` — crash forensics: fsync per-line kernel log and 5 Hz `/proc/interrupts` snapshots, to catch state that doesn't survive a reset
- `tptest.py` — the original user-space TLMM bit-bang I²C + power-sequencing probe that cornered the egpio bug before it was understood

## Known issues

Honest list — this is a PoC:

- **GPU artifacts** — freedreno renders correctly (verified via `grim` screenshots), but the CPU blit of the GPU buffer to the `simpledrm` firmware framebuffer shows streak/tearing artifacts. Suspected cache-coherency / tiling-resolve mismatch on the render→scanout copy. Not yet fixed.
- **Cable-event crash** — replugging USB power can make the device freeze, causing it to hard reset later on (survives fine in the bootloader, so it's kernel-side — suspected an unhandled PMIC/charger IRQ path; there is no charging stack yet).
- **Touch doesn't rotate** — touch coordinates aren't transformed with the display orientation in Phosh.
- No DSI panel driver yet (display is the UEFI framebuffer via simpledrm), no hardware backlight control, no modem/wifi/bluetooth bring-up.

## Credits & licensing

Kernel patches are derivatives of the Linux kernel and carry its **GPL-2.0** license. Built on the [sm8350-mainline](https://github.com/sm8350-mainline) device tree and the postmarketOS userspace. UEFI side is [Project-Silicium/Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium).

No Qualcomm/OnePlus proprietary firmware is included in this repository. To actually boot you must supply your own vendor firmware (GMU/SQE/zap-shader, etc.) from a device you own.
