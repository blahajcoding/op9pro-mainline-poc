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

## Testing

> **⚠️ WARNING**: The following instructions will erase all your data, and potentially put your device at getting risk of being bricked. Please do not come to me crying saying that your device got bricked because of this.

How our method of flashing works is that the core Android boot/system partitions are never touched — the bootloader is loaded only through `fastboot boot uefi.img` (never flashed), so Android stays recoverable via fastboot/EDL. The damage is minimal. **However**, we overwrite `userdata`, so your Android user data *will* be erased.

### Prerequisites

You'll need the following:

- An unlocked bootloader (obviously)
- Your own build of Mu-Silicium (refer to [`uefi/README.md`](uefi/README.md) for build guidance)
- The following tools:
	* `android-tools`
	* `mtools`
	* `ssh` (available as OpenSSH)
	* `pmbootstrap` (if you're building your own rootfs)

### Building
We'll use `pmbootstrap` to build the image. Start off with `pmbootstrap init`. Select the following:

- Channel: edge
- Vendor: oneplus
- Device codename: lemonadep
- User interface: gnome-mobile (or choose console, then install phosh later)
- Install systemd?: Default

Considering that the device is archived and in the testing repo, we need to build all the packages from scratch. This will build a kernel, but we'll be using our own in house kernel.
```bash
pmbootstrap config build_pkgs_on_install True
```
Now, we can run `pmbootstrap install` to build our rootfs. When it's done, we'll get our sparse image in `~/.local/var/pmbootstrap/chroot_native/home/pmos/rootfs/` as `oneplus-lemonadep.img` Considering it's a sparse image, we need to convert into a raw image.
```bash
simg2img oneplus-lemonadep.img raw.img 
```
Now, let's latch onto the pmos_root image. We can do this via the command `sudo losetup -b 4096 -P -f --show raw.img`. We'll then look at where fdisk says the root image is. Let's say that the image is mounted at /dev/loop0 (which it usually is, if no other loop images have been mounted).
```bash
sudo fdisk -l /dev/loop0
Disk /dev/loop0: 2.34 GiB, 2512388096 bytes, 613376 sectors
Units: sectors of 1 * 4096 = 4096 bytes
Sector size (logical/physical): 4096 bytes / 4096 bytes
I/O size (minimum/optimal): 4096 bytes / 4096 bytes
Disklabel type: gpt
Disk identifier: C2DAC080-5C00-440C-B5BF-34A67B3222A9

Device        Start    End Sectors  Size Type
/dev/loop0p1   2048 250111  248064  969M EFI System
/dev/loop0p2 250112 613119  363008  1.4G Linux root (ARM-64)

```
`/dev/loop0p2` is exactly what we want. Let's use `dd` to extract it.
```bash
sudo dd if=/dev/loop0p2 of=pmos-root.ext4 bs=4M
```
And we finally have our rootfs.

### Preparing the rootfs

Two things must be injected into the rootfs *before* flashing, or the device boots to nothing you can reach:

1. An **fstab** entry so `/` mounts from the right partition.
2. The **`usb-gadget-kick.service`** (in [`scripts/`](scripts/)) enabled — it recovers the dwc3 gadget left dirty by UEFI and brings up `usb0` at `172.16.42.1`, which is your only way in over USB.

Do it offline with `debugfs` — no loop-mount, no root filesystem mounted. Run these from the [`scripts/`](scripts/) directory (or pass a full path to `usb-gadget-kick.service`), since `debugfs write` reads the source file from the current directory:

```bash
# fstab: root on the userdata partition
debugfs -w -R 'write /dev/stdin /etc/fstab' pmos-root.ext4 <<< '/dev/sda20 / ext4 defaults 0 0'

# drop the service in and enable it (symlink into multi-user.target.wants)
debugfs -w -R 'write usb-gadget-kick.service /etc/systemd/system/usb-gadget-kick.service' pmos-root.ext4
debugfs -w -R 'symlink /etc/systemd/system/multi-user.target.wants/usb-gadget-kick.service /etc/systemd/system/usb-gadget-kick.service' pmos-root.ext4
```

### Flashing
First, we'll reboot into TWRP via `fastboot boot twrp.img` (`fastboot reboot recovery` if you've installed it). On our computer, we'll run `adb shell`. We'll go through a method that completely avoids partitioning the UFS, and tactically try and find any non-destructive partitions to overwrite. Let's demonstrate. We need to find a partition that's a bit above 250MB, and does absolutely nothing. Well, that's exactly what `opluslog` is. Zero documentation about this on Google, but if you think it's really important, it's obtainable via EDL.

Let's check where `opluslog` is.
```bash
ls -l /dev/block/by-name/ | grep opluslog
lrwxrwxrwx 1 root root 16 1970-03-15 02:45 opluslog -> /dev/block/sda11
```
We also need to find out where the userdata partition is - that's the PostmarketOS partition.
```bash
ls -l /dev/block/by-name/ | grep userdata
lrwxrwxrwx 1 root root 16 1970-03-15 02:45 userdata -> /dev/block/sda20
```
`sda11` will be where the EFI system partition will be, that holds the kernel and the EFI image holds the stub to boot Linux. `sda20` will be where our rootfs will be, **but remember the flashing over this will destroy our Android userdata.**

We'll be using `dd` through `adb exec-in`, to avoid unnecessary data transfers, and write directly to the partition. But first, we'll create the ESP image, that contains our modified kernel, and the device tree for our phone. We'll run the following on your computer:
```bash
# Create a 200MB partition, so it fits into the opluslog partition
dd if=/dev/zero of=esp.img bs=1M count=200
# Format the partition as FAT16, and match the logical sectors that our UFS wants
mkfs.vfat -F 16 -S 4096 esp.img
# Prepare our image
mmd   -i esp.img ::/EFI ::/EFI/LINUX
mcopy -o -i esp.img _linux/arch/arm64/boot/Image ::/EFI/LINUX/Image
mcopy -o -i esp.img lemonadep.dtb ::/EFI/LINUX/lemonadep.dtb
```
And if you ever recompile the kernel:
```bash
mcopy -o -i esp.img _linux/arch/arm64/boot/Image ::/EFI/LINUX/Image
```
Now, let's go back into `adb shell` and flash our images. Before, we checked that our ESP partition would be at `/dev/sda11` (`opluslog`), and our userdata partition would be at `/dev/sda20`. **Use the exact nodes your own `by-name` lookup returned — the numbers below are this device's and are not guaranteed to match yours.**
```bash
adb exec-in 'dd of=/dev/block/sda11 bs=4M conv=fsync' < esp.img        # ESP    -> opluslog
adb exec-in 'dd of=/dev/block/sda20 bs=4M conv=fsync' < pmos-root.ext4  # rootfs -> userdata
```
And just to be sure, let's verify the ESP write (first 200 MB) matches:
```bash
adb shell 'dd if=/dev/block/sda11 bs=4096 count=51200 | md5sum'
head -c $((4096*51200)) esp.img | md5sum
```
Both md5s must be identical. (To verify the rootfs too, read back `count = ceil(rootfs_size / 4096)` blocks from `sda20` and compare against `pmos-root.ext4`.)

### Booting

Nothing was flashed — we boot the UEFI image from RAM each time:
```bash
fastboot boot Mu-lemonadep.img
```
UEFI loads the kernel from the ESP, hands off to postmarketOS, and `usb-gadget-kick.service` brings up the link. SSH in:
```bash
ssh venus@172.16.42.1        # default pmOS password
```
First boot only — grow the root filesystem to fill the whole partition:
```bash
sudo resize2fs /dev/sda20
```

## Credits & licensing

Kernel patches are derivatives of the Linux kernel and carry its **GPL-2.0** license. Built on the [sm8350-mainline](https://github.com/sm8350-mainline) device tree and the postmarketOS userspace. UEFI side is [Project-Silicium/Mu-Silicium](https://github.com/Project-Silicium/Mu-Silicium).

No Qualcomm/OnePlus proprietary firmware is included in this repository. To actually boot you must supply your own vendor firmware (GMU/SQE/zap-shader, etc.) from a device you own.
