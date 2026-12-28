# Armbian

Upstream Armbian build framework paired with the external `armbian-sun8i-t153` `USERPATCHES_PATH` repository for **Alientek ATK-DLT153S (`sun8i-t153`)**, producing bootable TF card images (Debian 13 `trixie`, `armhf`, minimal CLI) and upgradeable `.deb` packages. See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for current directories and tags.

- **Upstream Armbian**: [`armbian/build`](https://github.com/armbian/build) (unmodified)
- **External `USERPATCHES_PATH` repo**: `0b1000/armbian-sun8i-t153` (branch `main`)
- **Patch directories** (synced via `./build.sh repo export`):
  - `<armbian-ext>/kernel/archive/sun8i-t153-<x.y>/`
  - `<armbian-ext>/u-boot/u-boot-sun8i-t153/`

## 1. Host Prerequisites

Install the common base packages and check disk space (~20 GiB+) following [setup.md#1-common-base-packages](setup.md#1-common-base-packages) and [setup.md#3-per-component-extra-packages](setup.md#3-per-component-extra-packages) (`compile.sh` installs remaining Armbian dependencies automatically).

Before building after modifying Linux or U-Boot, run `./build.sh repo export` from the project root so Armbian uses the latest patch series from [kernel.md](kernel.md) and [u-boot.md](u-boot.md).

## 2. Build Full TF Card Image

Run from the project root (`INSTALL_ARMBIAN_FIRMWARE="no"` is set in `sun8i-t153.conf`; `./build.sh` passes `USERPATCHES_PATH=<armbian-ext>` and non-interactive flags to `compile.sh`, piping through `cat` to avoid `pv -c` blocking):

```bash
./build.sh armbian build all
```

Outputs are placed under `<armbian-build>/output/images/` (e.g. `Armbian-unofficial_*_Atk-dlt153s_trixie_current_*_minimal.img.xz`).

Image layout notes:
- Single MBR `ext4` partition starting at sector `8192`
- `u-boot-sunxi-with-spl.bin` written at `8 KiB`
- `CONFIG_BOOTSTD_FULL=y` / `CONFIG_BOOTMETH_SCRIPT=y`, `kernel_addr_r=0x46000000`
- **Do not overwrite an existing TF card without confirming its data first.**

## 3. Update Kernel / DTB / U-Boot (Without Reflashing)

`sun8i-t153` is not published in upstream Armbian apt repositories. After running `./build.sh repo export`, rebuild only the changed `.deb` package(s) from the project root:

```bash
# Kernel + DTB (outputs output/debs/linux-image-* and linux-dtb-*)
./build.sh armbian build kernel

# U-Boot (outputs output/debs/linux-u-boot-*)
./build.sh armbian build uboot
```

Copy the generated `.deb` files to the board and install them. Installing `linux-u-boot` only unpacks files under `/usr/lib/` and **does not** overwrite the `8 KiB` boot sector automatically — call `write_uboot_platform` explicitly:

```bash
# Kernel + DTB
sudo dpkg -i linux-image-current-sun8i-t153_*.deb linux-dtb-current-sun8i-t153_*.deb

# U-Boot (writes u-boot-sunxi-with-spl.bin to /dev/mmcblk0 @ 8 KiB)
sudo dpkg -i linux-u-boot-atk-dlt153s-current_*.deb
sudo bash -c 'source /usr/lib/u-boot/platform_install.sh && write_uboot_platform "$DIR" /dev/mmcblk0 && sync'

sudo reboot
```

> **Notes**:
> - Armbian keeps peripheral drivers as `=m` in `<armbian-ext>/config/sources/families/sun8i-t153.conf` (rebuild `kernel` `.deb` for updated RPMsg/driver modules).
> - Optional RGB LCD overlay (`sun8i-t153-atk-dlt153s-rgb-7-600p.dtbo`, SDK placeholder overlay composite target — actual board has no such panel) is built from [kernel.md](kernel.md).
> - See [`../README.md`](../README.md#serial-consoles) and [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md) for serial setup and status.
