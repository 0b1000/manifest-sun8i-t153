# U-Boot

Mainline U-Boot port for **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S-NAND** using an **all-open-source** boot chain: open-source SPL (DDR4 init + SPI-NAND) + built-in **ARMv7 PSCI v1.0** (SRAM_C `0x44000`, zero OP-TEE blob) + U-Boot Proper. See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for the current version, directory, branch, and base tag.

- **Repository**: `0b1000/u-boot-sun8i-t153`
- **Upstream remote (optional for rebase)**: `https://source.denx.de/u-boot/u-boot.git`
- **Defconfig & fragment**: `sun8i-t153-atk-dlt153s-nand_defconfig` + `<br2-ext>/board/alientek/atk-dlt153s-nand/uboot.fragment`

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

# Export identical patch series into br2-sun8i-t153 and armbian-build
./build.sh repo sync-patches
```

Patches are exported to:
- `<br2-ext>/board/alientek/atk-dlt153s-nand/patches/uboot/`
- `<armbian-build>/patch/u-boot/u-boot-sun8i-t153/`

Note that `dts/upstream/` inside U-Boot is kept in sync with the Linux tree (see [kernel.md](kernel.md)).

## 4. SPI-NAND Layout & Safe Testing

| MTD Partition | Offset | Size | Image |
| :--- | :--- | :--- | :--- |
| `mtd0` (`spl`) | `0x00000000` | `256 KiB` | `sunxi-spl.bin` (written at `0x0` and `0x20000`) |
| `mtd1` (`uboot`) | `0x00040000` | `1.5 MiB` | `u-boot-sunxi-with-spl.fit.fit` |
| `mtd2` (`env`) | `0x001c0000` | `256 KiB` | Persistent U-Boot environment (`CONFIG_ENV_IS_IN_MTD=y`, `CONFIG_ENV_MTD_DEV="env"`) |
| `mtd3` (`kernel`) | `0x00200000` | `10 MiB` | `kernel.itb` (`zImage` + base DTB + `.dtbo` overlays) |
| `mtd4` (`ubi`) | `0x00c00000` | `500 MiB` | `rootfs.ubi` |

- **RAM-only testing (DDR4 via `xfel`)**: Follow [buildroot.md#4-safe-ram-only-boot-via-xfel](buildroot.md#4-safe-ram-only-boot-via-xfel), substituting your standalone `out/<u-boot-dir>/u-boot.bin` at `0x43500000`. Because SPL runs in SRAM at `0x40000` (shared with the BootROM FEL path), **never** write `sunxi-spl.bin` to `0x40000` while in FEL mode.
- **SPI-NAND flashing (`mtd0`/`mtd1`)**: To update only SPL or U-Boot Proper FIT, follow the `mtd0` (`out/<u-boot-dir>/spl/sunxi-spl.bin`) and `mtd1` (`out/<u-boot-dir>/u-boot-sunxi-with-spl.fit.fit`) steps in [buildroot.md#5-flash-spi-nand-via-xfel](buildroot.md#5-flash-spi-nand-via-xfel).
- **Armbian TF card updates**: see [armbian.md#3-update-kernel--dtb--u-boot-without-reflashing](armbian.md#3-update-kernel--dtb--u-boot-without-reflashing).
- **Serial console**: connect Linux/U-Boot `UART0` (`PB9`/`PB10`, 115200 8N1) — see [`../README.md`](../README.md#serial-consoles).

## 5. Dynamic FIT Overlays

The SPI-NAND FIT image (`kernel.itb`) embeds standalone `.dtbo` subimages (`dtbo-<name>`) and overlay-only configuration nodes (`conf-<name>`). Set the `overlays` environment variable to a space-separated list of suffixes to chain them onto the base `conf-nand` configuration via native `bootm`:

| Suffix | FIT Node / Config | Purpose |
| :--- | :--- | :--- |
| `esp-hosted-spi` | `dtbo-esp-hosted-spi` / `conf-esp-hosted-spi` | Espressif coprocessor running `esp-hosted-linux` over SPI2 (`PE1`–`PE4`, `PK7`–`PK9`) |
| `rgb-7-600p` | `dtbo-rgb-7-600p` / `conf-rgb-7-600p` | Optional 7-inch 1024x600 RGB LCD panel overlay (SDK placeholder; actual board has no panel) |

At the U-Boot prompt:

```text
# Enable one or more overlays persistently
setenv overlays "esp-hosted-spi"
# setenv overlays "esp-hosted-spi rgb-7-600p"
saveenv

# Disable overlays and return to plain conf-nand
setenv overlays
saveenv
```

Behavior notes:
- **Empty / unset `overlays`**: boots `bootm ${fit_addr_r}#${fit_conf}` directly (whitespace-only values also resolve to `conf-nand`).
- **Unknown overlay name**: `fit_boot` pre-checks `/configurations/conf-<name>` before invoking `bootm`, prints `ERROR: unknown overlay conf-<name>`, clears temporary env variables (`ov`, `ov_fdt`, `ov_ok`, `fit_spec`), and aborts boot cleanly.
- **Native chaining**: valid suffixes execute `bootm ${fit_addr_r}#conf-nand#conf-<name>...` with dynamic FDT buffer growth and per-image SHA-256 verification. (Note: if a `conf-<name>` node exists but its `dtbo-<name>` fails hash verification, upstream `boot_get_fdt_fit()` currently logs the failure and continues.)
- **Upgrading U-Boot default scripts**: because `mtd2` (`env`) is persistent, saved `fit_boot` overrides new compiled-in defaults. After flashing a U-Boot update that changes `atk-dlt153s-nand.env`, run `env default -a`, re-set any custom variables such as `overlays`, and run `saveenv`.
- **Adding a new overlay**: add the `.dtso` (and `Makefile` composite target) in Linux → mirror it to U-Boot `dts/upstream/` and `board/sunxi/MAINTAINERS` → add it to `BR2_LINUX_KERNEL_INTREE_DTSO_NAMES` and add matching `dtbo-<name>` / `conf-<name>` nodes in `<br2-ext>/board/alientek/atk-dlt153s-nand/kernel.its`.

## 6. Network Boot (DHCP / TFTP / NFSv3)

Requires an existing TFTP server and NFSv3 export (`rw,sync,no_subtree_check,no_root_squash,insecure`).

```bash
cp manifest/.env.local.example manifest/.env.local   # edit NET_*
./build.sh net deploy all                            # or tftp | nfs
./build.sh net boot                                  # execute DHCP + TFTP + NFSv3 boot over UART0
```

See [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md) for current bring-up status and hardware notes.
