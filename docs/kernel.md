# Linux Kernel

Mainline Linux port for the **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S** board. See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for the current version, directory, branch, and base tag.

- **Repository**: `0b1000/linux-sun8i-t153`
- **Upstream remote (optional for rebase)**: `https://github.com/gregkh/linux.git`
- **Defconfig & fragment**: `sunxi_defconfig` + `<br2-ext>/board/alientek/atk-dlt153s/linux.fragment`
- **Board DTS**: `arch/arm/boot/dts/allwinner/sun8i-t153-atk-dlt153s.dts`
- **Optional overlays**:
  - `arch/arm/boot/dts/allwinner/sun8i-t153-atk-dlt153s-esp-hosted-spi.dtso` (SPI2 ESP-Hosted coprocessor)
  - `arch/arm/boot/dts/allwinner/sun8i-t153-atk-dlt153s-rgb-7-600p.dtso` (7-inch 1024x600 RGB LCD placeholder)

## 1. Host Prerequisites

Install the common base packages, ARMv7 cross-compiler, and Linux extra packages (`libelf-dev`, `lzop`, `u-boot-tools`) following [setup.md](setup.md#1-common-base-packages), [setup.md#2-armv7-toolchain--xfel](setup.md#2-armv7-toolchain--xfel), and [setup.md#3-per-component-extra-packages](setup.md#3-per-component-extra-packages).

## 2. Standalone Kernel & DTB Build

Run from the project root directory (`./build.sh` resolves repo directories from `default.xml` and auto-detects `CROSS_COMPILE`):

```bash
./build.sh kernel build
```

For targeted `make` invocations (for example `menuconfig` or `W=1` driver builds), use the passthrough:

```bash
./build.sh kernel make menuconfig
```

Key outputs under `out/<linux-dir>/arch/arm/boot/`:
- `zImage` — compressed ARMv7 kernel image
- `dts/allwinner/sun8i-t153-atk-dlt153s.dtb` — base board device tree (5 SPI-NAND `fixed-partitions`: `spl`, `uboot`, `env`, `kernel`, `ubi`)
- `dts/allwinner/sun8i-t153-atk-dlt153s-esp-hosted-spi.dtbo` — optional SPI2 ESP-Hosted coprocessor overlay
- `dts/allwinner/sun8i-t153-atk-dlt153s-rgb-7-600p.dtbo` — optional RGB LCD overlay (SDK placeholder overlay composite target; actual board has no such panel)

See [u-boot.md#5-fit-overlay-configurations](u-boot.md#5-fit-overlay-configurations) for selecting `.dtbo` overlay configurations in `boot.itb` (and `extlinux.conf` `fdtoverlays` on TF card).

> **Important E907 / Zephyr coupling**:
> - Changing `reserved-memory` (`0x42100000`–`0x42400000`) or shared expansion header pins/peripherals affects Zephyr E907 (see [zephyr.md](zephyr.md)).
> - Keep U-Boot's `dts/upstream/` in sync after board DTS edits (see [u-boot.md#3-static-check--patch-export](u-boot.md#3-static-check--patch-export)).
> - Keep `sunxi_defconfig` untouched; distro `=y`/`=m` policy lives in Buildroot's `linux.fragment` and Armbian's `sun8i-t153.conf`.

## 3. Code Quality & Static Checks

All commits on top of the repo's `base-*` tag must pass `checkpatch.pl --strict` with **0 errors**:

```bash
./build.sh kernel check
```

When modifying drivers or DT bindings, also compile affected files with `W=1` (and run `dt_binding_check` / `dtbs_check` + `C=1` sparse if `dtschema` and `sparse` are installed on your host):

```bash
./build.sh kernel make W=1 drivers/net/can/bosch/m_can/ # example
```

## 4. Exporting Patches to Buildroot & Armbian

After committing changes in the Linux repository, run from the project root:

```bash
./build.sh repo export
```

This exports `git format-patch <base-tag>..HEAD` into both:
- `<br2-ext>/board/alientek/atk-dlt153s/patches/linux/`
- `<armbian-build>/patch/kernel/archive/sun8i-t153-<x.y>/`

and verifies zero diff between them.

## 5. Deployment & `xfel` Testing

- **RAM-only test (DDR4 via `xfel`)**: Follow [buildroot.md#4-safe-ram-only-boot-via-xfel](buildroot.md#4-safe-ram-only-boot-via-xfel), substituting your standalone `out/<linux-dir>/arch/arm/boot/zImage` and `out/<linux-dir>/arch/arm/boot/dts/allwinner/sun8i-t153-atk-dlt153s.dtb` (keeping `u-boot.bin` and `rootfs.cpio.gz` from Buildroot).
- **SPI-NAND (`mtd3: ubi`, static volume `boot`)**: Package `zImage` + DTB into `boot.itb` inside `rootfs.ubi` via Buildroot and run `./build.sh xfel flash boot` (updates only `boot`, preserves `rootfs` & `data`) or `./build.sh xfel flash ubi` following [buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash](buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash) (or update in-place from Linux via `ubiupdatevol /dev/ubi0_0 boot.itb`).
- **Armbian (TF card)**: Rebuild `.deb` packages via [armbian.md#3-update-kernel--dtb--u-boot-without-reflashing](armbian.md#3-update-kernel--dtb--u-boot-without-reflashing) (`./build.sh armbian build kernel`).

See [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md) for current driver status, hardware traps, and upstream submission notes.
