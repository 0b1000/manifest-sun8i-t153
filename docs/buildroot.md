# Buildroot

Upstream Buildroot with the `br2-sun8i-t153` external tree, producing SPI-NAND UBI/UBIFS, initramfs, and SD card images for the **Alientek ATK-DLT153S (`sun8i-t153`)**. See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for current versions, directories, and tags.

- **Upstream Buildroot**: [`buildroot/buildroot`](https://github.com/buildroot/buildroot) (unmodified)
- **External tree**: `0b1000/br2-sun8i-t153` (branch `main`)
- **Defconfig**: `alientek_atk_dlt153s_defconfig`
- **SPI-NAND target**: `GD5F4GM8UEYIG` (512 MiB, PEB 128 KiB, Page 2048B, LEB 126976B)
- **Toolchain**: built-in **Arm ARM 15.2.rel1** prebuilt toolchain (`BR2_TOOLCHAIN_EXTERNAL_ARM_ARM=y`), downloaded automatically from `developer.arm.com` on first build

## 1. Host Prerequisites

Install the common base packages, Buildroot extra packages (`unzip`, `file`, `patch`, `sed`, `libusb-1.0-0-dev`), and `xfel` following [setup.md](setup.md#1-common-base-packages), [setup.md#2-armv7-toolchain--xfel](setup.md#2-armv7-toolchain--xfel), and [setup.md#3-per-component-extra-packages](setup.md#3-per-component-extra-packages).

## 2. Build Modes

Run all commands from the project root directory (`./build.sh` resolves repo directories from `default.xml`):

### Mode A: Fast Local Development Build (`local.mk` override)

Builds directly from the local Linux and U-Boot working trees using `LINUX_OVERRIDE_SRCDIR` and `UBOOT_OVERRIDE_SRCDIR`:

```bash
./build.sh buildroot build --mode local
```

### Mode B: Reproducible Upstream Tarball + Patchset Build

Omits `BR2_PACKAGE_OVERRIDE_FILE`. Buildroot downloads the upstream Linux and U-Boot tarballs pinned in `alientek_atk_dlt153s_defconfig` and applies the patches stored in `<br2-ext>/board/alientek/atk-dlt153s/patches/{linux,uboot}/` (keep them in sync with `./build.sh repo export`):

```bash
./build.sh buildroot build --mode tar
```

For targeted `make` invocations (for example `menuconfig` or `uboot-reconfigure`), use `./build.sh buildroot make [--mode local|tar] <args...>` (defaults to `BR2_MODE`, else `local`).

### Incremental Rebuild After Kernel Upgrade

Avoid `./build.sh buildroot clean` during routine kernel upgrades (it rebuilds `host-python3`, `host-libopenssl`, `host-eudev`, etc.). Remove stale module directories and rebuild only the kernel and out-of-tree modules:

```bash
rm -rf out/buildroot-mainline/target/lib/modules/<old-version>
./build.sh buildroot make linux-rebuild
./build.sh buildroot make esp-hosted-linux-rebuild
./build.sh buildroot build --mode local
```

## 3. Generated Images (`out/buildroot-mainline/images/`)

| File | Description |
| :--- | :--- |
| `sunxi-spl.bin` | Open-source U-Boot SPL (SRAM `0x40000`, DDR4 512 MiB init) |
| `u-boot.bin` | Mainline U-Boot Proper (`0x43500000`) |
| `u-boot-sunxi-with-spl.bin` | Combined SPL + U-Boot FIT image |
| `u-boot-sunxi-with-spl.fit.fit` | U-Boot Proper FIT image (`mtd1` @ `0x40000`) |
| `boot.itb` | SHA256-verified FIT image containing `LZ4` `zImage` + DTB + `.dtbo` overlays (UBI static volume `boot`) |
| `zImage` | Mainline Linux `LZ4`-compressed ARM kernel |
| `sun8i-t153-atk-dlt153s.dtb` | Board device tree with 4 SPI-NAND `fixed-partitions` (`spl`, `uboot`, `env`, `ubi`) |
| `rootfs.cpio.gz` | Gzipped initramfs for zero-flash `xfel` RAM boot |
| `rootfs.ubifs` / `rootfs.ubi` | SPI-NAND UBIFS (`zstd`) / 4-volume UBI (`boot`, `fm_seed`, `rootfs`, `data[autoresize]`; `PEB=128KiB`, `Page=2048B`, `LEB=126976B`) |
| `boot.ext4` | Pure `ext4` TF card boot partition (`extlinux.conf`, `zImage`, DTB, `.dtbo`) |
| `sdcard.img` | Bootable SD card image (`u-boot-sunxi-with-spl.bin` + `boot.ext4` + `rootfs.ext4`) |

## 4. Safe RAM-Only Boot via `xfel`

With the board in FEL mode (zero flash modification):

```bash
IMG=out/buildroot-mainline/images

xfel ddr atk-dlt153s
xfel write 0x43500000 "$IMG/u-boot.bin"
xfel write 0x46000000 "$IMG/zImage"
xfel write 0x43000000 "$IMG/sun8i-t153-atk-dlt153s.dtb"
xfel write 0x49000000 "$IMG/rootfs.cpio.gz"
xfel exec 0x43500000
```

At the U-Boot prompt:

```text
setenv bootargs "console=ttyS0,115200"
bootz 0x46000000 0x49000000:<rootfs.cpio.gz_hex_size> 0x43000000
```

## 5. Flash SPI-NAND via `./build.sh xfel flash`

Use `./build.sh xfel flash [-y] [--baud R] [all|spl|uboot|env|ubi|boot|rootfs]` instead of raw `xfel spinand write`:

```bash
./build.sh xfel flash all      # Flash spl, uboot, clear env, ubi (boot+rootfs+data) and reset
./build.sh xfel flash ubi      # Flash the full UBI container (mtd3, recreates data)
./build.sh xfel flash boot     # Update only UBI volume 'boot' (boot.itb, preserves rootfs & data)
./build.sh xfel flash rootfs   # Update only UBI volume 'rootfs' (rootfs.ubifs, preserves boot & data)
```

> **Cold vs warm FEL (`xfel spinand write`):** Linux and U-Boot disable `GD5F4GM8UEYIG` on-die ECC (`0xB0` bit 4 `ECC_EN=0`) at probe time. After a **warm `reboot fel`** (no power cycle), `xfel v1.4.0`'s `0xFF` soft reset does **not** re-enable `ECC_EN`, so raw `xfel spinand write` leaves ECC OOB bytes at `0xFF` (U-Boot `mtd read` fails with `-74` / `EBADMSG`). **Cold power-on FEL** avoids that warm state, though raw `xfel spinand write` still does not skip factory bad blocks. `./build.sh xfel flash` works identically for both cold and warm FEL via RAM U-Boot `mtd erase`/`mtd write` (valid hardware ECC, bad-block skipping, and ~2.5x faster).

Partition offsets match [u-boot.md#4-spi-nand-layout--safe-testing](u-boot.md#4-spi-nand-layout--safe-testing) (`mtd0`–`mtd3`). **Confirm target partition backups before erasing.**

<details>
<summary>Manual raw <code>xfel spinand</code> fallback (cold power-on FEL only, does not skip bad blocks)</summary>

```bash
IMG=out/buildroot-mainline/images

xfel spinand erase 0x0 0x40000 && \
  xfel spinand write 0x0 "$IMG/sunxi-spl.bin" && \
  xfel spinand write 0x20000 "$IMG/sunxi-spl.bin"
xfel spinand erase 0x40000 0x180000 && \
  xfel spinand write 0x40000 "$IMG/u-boot-sunxi-with-spl.fit.fit"
xfel spinand erase 0x1c0000 0x40000
xfel spinand erase 0x200000 0x1fe00000 && \
  xfel spinand write 0x200000 "$IMG/rootfs.ubi"
xfel reset
```

</details>

For serial adapter tips, see [`../README.md`](../README.md#serial-consoles); for bring-up status and open tasks, see [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md).
