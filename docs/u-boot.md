# U-Boot

Mainline U-Boot port for **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S** using an **all-open-source** boot chain: open-source SPL (DDR4 init + SPI-NAND) + built-in **ARMv7 PSCI v1.0** (SRAM_C `0x44000`, zero OP-TEE blob) + U-Boot Proper. See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for the current version, directory, branch, and base tag.

- **Repository**: `0b1000/u-boot-sun8i-t153`
- **Upstream remote (optional for rebase)**: `https://github.com/u-boot/u-boot.git`
- **Defconfig**: `sun8i-t153-atk-dlt153s_defconfig`

## 1. Host Prerequisites

Install the common base packages, ARMv7 cross-compiler, and U-Boot extra packages (`swig`, `python3-setuptools`, `python3-pyelftools`, `libfdt-dev`, `libgnutls28-dev`, `uuid-dev`, `pkg-config`) following [setup.md](setup.md#1-common-base-packages), [setup.md#2-armv7-toolchain--xfel](setup.md#2-armv7-toolchain--xfel), and [setup.md#3-per-component-extra-packages](setup.md#3-per-component-extra-packages).

## 2. Standalone U-Boot Build

Run from the project root directory (`./build.sh` resolves repo directories from `default.xml` and auto-detects `CROSS_COMPILE`):

```bash
./build.sh uboot build
```

For targeted `make` invocations (for example `menuconfig` or `savedefconfig`), use:

```bash
./build.sh uboot make savedefconfig
```

Key outputs under `out/<u-boot-dir>/`:
- `spl/sunxi-spl.bin` — open-source SPL (runs at SRAM `0x40000`, initializes 512 MiB DDR4)
- `u-boot.bin` — U-Boot Proper (`0x43500000`, suitable for RAM-only `xfel exec`)
- `u-boot-sunxi-with-spl.fit.fit` — U-Boot Proper FIT image (`mtd1` @ `0x40000`)
- `u-boot-sunxi-with-spl.bin` — combined SPL + U-Boot image (SD card @ `8 KiB`)

> **Buildroot tip**: After modifying a U-Boot `defconfig` or `.env` file when building through Buildroot, run `./build.sh buildroot make uboot-reconfigure` before rebuilding.

## 3. Static Check & Patch Export

```bash
# Checkpatch against the repo's base-* tag (must report 0 errors)
./build.sh uboot check

# Export identical patch series into buildroot-sun8i-t153 and armbian-sun8i-t153
./build.sh repo export
```

Patches are exported to:
- `<br2-ext>/board/alientek/atk-dlt153s/patches/uboot/`
- `<armbian-ext>/u-boot/u-boot-sun8i-t153/`

Note that `dts/upstream/` inside U-Boot is kept in sync with the Linux tree (see [kernel.md](kernel.md)).

## 4. SPI-NAND Layout & Safe Testing

| MTD Partition | Offset | Size | Image |
| :--- | :--- | :--- | :--- |
| `mtd0` (`spl`) | `0x00000000` | `256 KiB` | `sunxi-spl.bin` (written at `0x0` and `0x20000`) |
| `mtd1` (`uboot`) | `0x00040000` | `1.5 MiB` | `u-boot-sunxi-with-spl.fit.fit` |
| `mtd2` (`env`) | `0x001c0000` | `256 KiB` | Persistent U-Boot environment (`CONFIG_ENV_IS_IN_MTD=y`, `CONFIG_ENV_MTD_DEV="env"`) |
| `mtd3` (`ubi`) | `0x00200000` | `510 MiB` | `rootfs.ubi` (volumes: `boot` static `boot.itb`, `fm_seed`, `rootfs` UBIFS, `data` autoresize) |

- **Boot methods & size**: `u-boot.bin` is trimmed to ~`494 KiB` (dropping `LEGACY_IMAGE_FORMAT`, `DISTRO_DEFAULTS`, `BOOTSTD_DEFAULTS`, `BOOTMETH_SCRIPT`, `BOOTMETH_VBE`, `EFI_LOADER`, `ENV_IS_IN_FAT`, `CMD_FAT`/`FS_FAT`, `CMD_UBIFS`, and `ENV_VARS_UBOOT_CONFIG`), leaving only `extlinux` and `pxe` bootmeths (with `BOOTDEV_ETH` disabled to avoid cold-boot PXE delays, `CONFIG_SYS_BOOTM_LEN=0x1000000` for `LZ4` `zImage`, and `console_args=console=ttyS0,115200 quiet`).
- **RAM-only testing (DDR4 via `xfel`)**: Follow [buildroot.md#4-safe-ram-only-boot-via-xfel](buildroot.md#4-safe-ram-only-boot-via-xfel), substituting your standalone `out/<u-boot-dir>/u-boot.bin` at `0x43500000`. Because SPL runs in SRAM at `0x40000` (shared with the BootROM FEL path), **never** write `sunxi-spl.bin` to `0x40000` while in FEL mode.
- **SPI-NAND flashing (`mtd0`/`mtd1`)**: Use `./build.sh xfel flash spl` / `./build.sh xfel flash uboot` (see [buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash](buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash) for the cold vs warm FEL `GD5F4GM8UEYIG` ECC note).
- **Armbian TF card updates**: see [armbian.md#3-update-kernel--dtb--u-boot-without-reflashing](armbian.md#3-update-kernel--dtb--u-boot-without-reflashing).
- **Serial console**: connect Linux/U-Boot `UART0` (`PB9`/`PB10`, 115200 8N1) — see [`../README.md`](../README.md#serial-consoles).

## 5. FIT Overlay Configurations

The SPI-NAND FIT image (`boot.itb`, stored in UBI static volume `boot`) uses native multi-FDT configurations (`fdt = "fdt-default", "dtbo-<name>"`). Select a configuration with `fit_conf` (no custom hush loop script):

| `fit_conf` | Purpose |
| :--- | :--- |
| `conf-default` | Base board device tree (`sun8i-t153-atk-dlt153s.dtb`) |
| `conf-esp-hosted-spi` | Base DT + `esp-hosted-spi` overlay (ESP coprocessor over SPI2: `PE1`–`PE4`, `PK7`–`PK9`) |

At the U-Boot prompt:

```text
# Switch to ESP-Hosted SPI2 configuration persistently
setenv fit_conf "conf-esp-hosted-spi"
saveenv

# Return to plain base configuration
setenv fit_conf "conf-default"
saveenv
```

For TF card boot, `/extlinux/extlinux.conf` on `boot.ext4` provides matching entries using standard `fdtoverlays`.

Behavior notes:
- **Upgrading U-Boot default scripts**: because `mtd2` (`env`) is persistent, saved `nand_boot` overrides new compiled-in defaults. After flashing a U-Boot update that changes `atk-dlt153s.env`, run `env default -a`, set `fit_conf` if needed, and run `saveenv`.
- **Adding a new overlay**: add the `.dtso` (and `Makefile` composite target) in Linux → mirror it to U-Boot `dts/upstream/` and `board/sunxi/MAINTAINERS` → add it to `BR2_LINUX_KERNEL_INTREE_DTSO_NAMES`, add a `dtbo-<name>` image and `conf-<name>` entry in `<br2-ext>/board/alientek/atk-dlt153s/kernel.its`, and optionally add a label in `extlinux.conf`.

## 6. PXE Boot (DHCP / TFTP / NFSv3)

Requires an existing TFTP server, NFSv3 export (`rw,sync,no_subtree_check,no_root_squash,insecure`), and DHCP options 66/67/209 scoped to `U-Boot.armv7` (`CONFIG_BOOTP_VCI_STRING`) so other LAN clients are unaffected:

- **Option 66 (`next-server`)**: `<server-ip>` (e.g. `192.0.2.10`)
- **Option 67 (`bootfile`)**: `<prefix>/pxelinux.0` (e.g. `t153/pxelinux.0`)
- **Option 209 (`pxelinux.configfile`)**: `pxelinux.cfg/default` (fetches the config in 1 TFTP request, skipping UUID/MAC/IP/`default-arm*` fallback probes)

OpenWrt (`uci` + `dnsmasq`) example (generates `dhcp-vendorclass=set:uboot_armv7,U-Boot.armv7`, `dhcp-boot=tag:uboot_armv7,t153/pxelinux.0,pxe-server,192.0.2.10`, and `dhcp-option=uboot_armv7,209,pxelinux.cfg/default`):

```sh
uci set dhcp.uboot_armv7=vendorclass
uci set dhcp.uboot_armv7.vendorclass='U-Boot.armv7'
uci set dhcp.uboot_armv7.networkid='uboot_armv7'
uci add_list dhcp.uboot_armv7.dhcp_option='209,pxelinux.cfg/default'

uci set dhcp.pxe_t153=boot
uci set dhcp.pxe_t153.networkid='uboot_armv7'
uci set dhcp.pxe_t153.filename='t153/pxelinux.0'
uci set dhcp.pxe_t153.serveraddress='192.0.2.10'
uci set dhcp.pxe_t153.servername='pxe-server'

uci commit dhcp && /etc/init.d/dnsmasq restart
```

To remove the OpenWrt rules: `uci delete dhcp.uboot_armv7 && uci delete dhcp.pxe_t153 && uci commit dhcp && /etc/init.d/dnsmasq restart`.

```bash
cp manifest/.env.local.example manifest/.env.local   # edit PXE_* for deploy
./build.sh pxe deploy all                            # deploys zImage, DTB, pxelinux.cfg/default, and NFS rootfs
./build.sh pxe boot                                  # execute autoload=no + dhcp + pxe get + pxe boot over UART0
```

Without DHCP options 66/67/209, run manually at the U-Boot prompt after `dhcp`: `setenv serverip <server-ip>; setenv bootfile <prefix>/pxelinux.0; pxe get; pxe boot`.

See [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md) for current bring-up status and hardware notes.
