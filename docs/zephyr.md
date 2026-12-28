# Zephyr RTOS (XuanTie E907)

Zephyr RTOS port for the XuanTie E907 RISC-V coprocessor on **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S** (`atk_dlt153s/t153/e907`). See [Workspace Layout](../README.md#workspace-layout) and `default.xml` for the current directory, branch, and base tag.

- **Repository**: `0b1000/zephyr-sun8i-t153`
- **Modules** (fetched automatically by `repo sync` at pinned SHAs):
  - `upstream/zephyr-modules/modules/lib/open-amp`
  - `upstream/zephyr-modules/modules/hal/libmetal`
- **Board docs**: `<zephyr-dir>/boards/alientek/atk_dlt153s/doc/index.rst`
- **RPMsg sample**: `<zephyr-dir>/samples/boards/alientek/atk_dlt153s/rpmsg_echo/`

## 1. Prerequisites & First-Time Setup

Complete [setup.md#4-zephyr-e907-setup](setup.md#4-zephyr-e907-setup) first.

## 2. Quick Build (`./build.sh`)

Run from the project root directory (`./build.sh` resolves `ZEPHYR_BASE` from `default.xml` and strips `rpmsg_echo` into `out/zephyr/amp_rv0.bin`):

```bash
./build.sh zephyr build rpmsg    # or: hello | expansion | all
```

If invoking `cmake` manually, export `ZEPHYR_BASE` (pointing to your `<zephyr-dir>`), `ZEPHYR_MODULES`, `ZEPHYR_TOOLCHAIN_VARIANT=zephyr`, and `ZEPHYR_SDK_INSTALL_DIR` (defaults are configured in `manifest/build.sh` and overridable via `manifest/.env.local`).

## 3. Optional Features & Expansion Header Overlays

- **GPIO (expansion header)**: `gpioa/b/d/e/j/k` default to `okay`. Do **not** touch `PK10` (owned by Linux `pwm0_ch6_pk_pins`) or clear bank-wide GPIO IRQ registers shared with Linux (for example `PJ0` `hp-det`).
- **Hardware FPU (F/D)**: Board default is `CONFIG_FPU=n` (`rv32imac`/`ilp32`) for minimal footprint. Applications may enable `CONFIG_FPU=y` and `CONFIG_FPU_SHARING=y` (`rv32imafdc`/`ilp32d`).
- **Linux-owned expansion header peripherals**: `spi2`, `uart7`, `i2c1`, `i2c4`, and `can1` default to `disabled` to avoid dual-core clock/pinmux conflicts (`spi2` is used by the Linux ESP-Hosted overlay). Enable them only after disabling the corresponding node in Linux. See `<zephyr-dir>/boards/alientek/atk_dlt153s/doc/index.rst` for complete pin/CCU/IRQ tables and pending 1.8 V `IRQ-IO` schematic mapping.

Use `./build.sh zephyr build expansion` to compile-check all four drivers (`CONFIG_GPIO`/`SPI`/`I2C`/`CAN`) with the generated `out/zephyr/expansion.conf` and `out/zephyr/expansion.overlay`.

## 4. Load & Verify on Linux

Connect both serial consoles using `/dev/serial/by-id/` (see [`../README.md`](../README.md#serial-consoles)):
- Linux `UART0` (`PB9`/`PB10`, 115200 8N1)
- E907 `UART2` (`PB0`/`PB1`, 115200 8N1)

Copy `out/zephyr/amp_rv0.bin` (via `scp` or `base64` over serial) to `/lib/firmware/amp_rv0.bin` on Linux and start `remoteproc0`:

```bash
echo stop > /sys/class/remoteproc/remoteproc0/state 2>/dev/null || true
echo amp_rv0.bin > /sys/class/remoteproc/remoteproc0/firmware
echo start > /sys/class/remoteproc/remoteproc0/state
```

> **Zero SPI-NAND wear tip**: For temporary tests, place the ELF under `/tmp/` (tmpfs), run `echo /tmp > /sys/module/firmware_class/parameters/path`, load it via `remoteproc0/firmware`, and clear the parameter afterward with `echo '' > /sys/module/firmware_class/parameters/path`.

Expected `UART2` output:

```text
# hello_world
*** Booting Zephyr OS build ... ***
Hello World! atk_dlt153s/t153/e907

# rpmsg_echo
*** Booting Zephyr OS build ... ***
T153 E907 RPMsg echo starting...
Linux virtio ready: status=0x7 vring0=(0x42140000,16) vring1=(0x42142000,16)
RPMsg endpoint 'rpmsg-echo' ready
```

### Bidirectional RPMsg Echo Test

Requires `CONFIG_RPMSG_VIRTIO`, `CONFIG_RPMSG_CHAR`, and `CONFIG_RPMSG_CTRL` in Linux — enabled as `=y` in Buildroot (`<br2-ext>/board/alientek/atk-dlt153s/linux.fragment`, see [buildroot.md](buildroot.md) and [kernel.md](kernel.md)) and as `=m` in Armbian (`<armbian-ext>/config/sources/families/sun8i-t153.conf`, see [armbian.md](armbian.md)).

```bash
echo rpmsg_chrdev > /sys/bus/rpmsg/devices/virtio0.rpmsg-echo.-1.1024/driver_override
echo virtio0.rpmsg-echo.-1.1024 > /sys/bus/rpmsg/drivers/rpmsg_chrdev/bind
exec 3<>/dev/rpmsg0
printf '%s' 'hello-e907' >&3
dd bs=128 count=1 <&3 2>/dev/null
exec 3>&-
# Expected reply: hello-e907
```

## 5. Shared DRAM Map (Reserved `no-map` in Linux)

| Region | Address | Size |
| :--- | :--- | :--- |
| `vdev0buffer` | `0x42100000` | `0x40000` (256 KiB) |
| `vdev0vring0` | `0x42140000` | `0x2000` (8 KiB) |
| `vdev0vring1` | `0x42142000` | `0x2000` (8 KiB) |
| `e907_dram` | `0x42144000` | `0x2bc000` (2800 KiB) |

See [`../MAINLINE_UPSTREAM_PROGRESS.md`](../MAINLINE_UPSTREAM_PROGRESS.md) for verified test results and remaining work.
