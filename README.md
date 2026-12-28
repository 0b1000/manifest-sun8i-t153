# manifest-sun8i-t153

`git-repo` manifests and documentation hub for the **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S** 100% open-source mainline port. All code, bindings, and patch series are expected to meet upstream mainline submission standards.

## Documentation Map

### Component Guides (`docs/`)

| Guide | Component | Summary |
| :--- | :--- | :--- |
| [`docs/setup.md`](docs/setup.md) | **Host Setup** (start here) | Shared packages, `repo`/SSH, ARMv7 toolchain, upstream `xfel`, and Zephyr SDK installation |
| [`docs/kernel.md`](docs/kernel.md) | **Linux Kernel** | Mainline build, `linux.fragment`, DTB/overlays, `checkpatch.pl --strict`, and patch export |
| [`docs/u-boot.md`](docs/u-boot.md) | **U-Boot** | Open-source SPL + ARMv7 PSCI v1.0 + U-Boot Proper build, SPI-NAND layout, and `xfel` testing |
| [`docs/buildroot.md`](docs/buildroot.md) | **Buildroot** | `local.mk` vs reproducible tarball builds, image list, `xfel` RAM boot, and SPI-NAND flashing |
| [`docs/armbian.md`](docs/armbian.md) | **Armbian** | TF card image build (`trixie`, minimal CLI) and in-place `.deb` upgrades |
| [`docs/zephyr.md`](docs/zephyr.md) | **Zephyr RTOS** (E907) | From-scratch SDK/venv setup, `hello_world` & `rpmsg_echo`, expansion header overlays, and `/dev/rpmsg0` echo test |

### Additional References

| Document | Audience | Contents |
| :--- | :--- | :--- |
| [`MAINLINE_UPSTREAM_PROGRESS.md`](MAINLINE_UPSTREAM_PROGRESS.md) | Status & notes (Chinese, `dev.xml`) | Porting goals, hardware memory map & traps, partition layout, verified matrix, and open tasks |
| `<zephyr-dir>/boards/alientek/atk_dlt153s/doc/index.rst` | Zephyr E907 board docs | Board features, shared memory map, and expansion header pin/CCU/IRQ table |
| `<zephyr-dir>/samples/boards/alientek/atk_dlt153s/rpmsg_echo/README.rst` | OpenAMP RPMsg sample | Minimal bidirectional echo sample reference |

## Quick Lifecycle CLI (`./build.sh`)

After syncing the workspace (and completing [`docs/setup.md`](docs/setup.md)), you can manage all components through `./build.sh` (symlinked to the workspace root):

```bash
./build.sh help                     # List all objects/actions and env overrides
./build.sh help serial              # Per-object help (kernel|uboot|buildroot|armbian|zephyr|repo|xfel|net|serial)
./build.sh repo status              # git status across all 6 writable repos
./build.sh repo check               # Linux checkpatch --strict & U-Boot checkpatch
./build.sh repo export              # Export Linux/U-Boot patches to br2 and armbian external repos
./build.sh kernel build             # Build Linux zImage/DTBs/modules (also: make/check/clean)
./build.sh kernel make menuconfig   # Pass any make args with ARCH/CROSS_COMPILE/O preset
./build.sh uboot make savedefconfig # Same make passthrough for U-Boot
./build.sh buildroot build --mode local   # Buildroot + local.mk (or '--mode tar' for tarball mode)
./build.sh buildroot make uboot-reconfigure
./build.sh armbian build all        # Armbian TF image (or 'kernel' / 'uboot'; also: exec <args...>)
./build.sh zephyr build rpmsg       # Zephyr E907 rpmsg_echo -> out/zephyr/amp_rv0.bin
./build.sh xfel enter               # Auto-enter FEL via UART0 (U-Boot/Linux shell)
./build.sh xfel ram                 # Safe DDR4 RAM-only boot via xfel + UART0 (auto-FEL -> login:)
./build.sh xfel flash boot          # Flash single target (all|spl|uboot|env|ubi|boot|rootfs)
./build.sh pxe deploy tftp          # Deploy TFTP/PXE/NFS assets (all|tftp|nfs; --kernel-src auto|linux|buildroot)
./build.sh pxe boot                 # Execute DHCP+PXE+NFSv3 boot over UART0
./build.sh serial uart0             # Open pyserial UART0 console (or 'uart2'; optional --baud R)
./build.sh serial exec uart0 "uname -a"  # Non-interactive command (also: 'wait <dev> <pat>')
./build.sh serial send uart0 ./a.bin /tmp/a.bin  # ZMODEM send with auto max-baud (also: 'recv')
./build.sh doctor                   # Read-only environment readiness check
./build.sh all                      # Shortcut: zephyr build && buildroot build
./build.sh clean                    # Shortcut: clean kernel/uboot/buildroot/zephyr outputs
```

## Workspace Sync (`git-repo`)

See [`docs/setup.md#1-common-base-packages`](docs/setup.md#1-common-base-packages) to install `git`, `repo`, and configure GitHub SSH keys before syncing.

### Build-Only Manifest (`default.xml`, HTTPS, shallow clone)

```bash
mkdir t153-mainline && cd t153-mainline
repo init -u https://github.com/0b1000/manifest-sun8i-t153.git -b main
repo sync -j4
```

### Development Manifest (`dev.xml`, SSH, full history & push-ready)

Removes `clone-depth="1"` on all 6 writable repositories and tags them with `groups="dev"` and `dest-branch` (keeping upstream `buildroot`, `armbian-build`, and `zephyr-modules` read-only):

```bash
mkdir t153-mainline && cd t153-mainline
repo init -u ssh://git@github.com/0b1000/manifest-sun8i-t153.git -b main -m dev.xml
repo sync -j4

# Check status across writable repos only
repo forall -g dev -p -c 'git status -s'

# Switch to local tracking branches matching each dest-branch
repo forall -g dev -p -c 'git checkout -B "$REPO_RREV" "github/$REPO_RREV"'

# Export Linux/U-Boot patches to br2 and armbian external repos
./build.sh repo export

# Push all writable repos back to GitHub
repo forall -g dev -p -c 'git push github "HEAD:$REPO_RREV"'
```

Optional upstream remotes for rebasing:

```bash
git -C <linux-dir> remote add upstream https://github.com/gregkh/linux.git
git -C <u-boot-dir> remote add upstream https://github.com/u-boot/u-boot.git
git -C <zephyr-dir> remote add upstream https://github.com/zephyrproject-rtos/zephyr.git
```

## Workspace Layout

### Maintained Repositories (`default,dev`)

| Path | Repository | Branch | Upstream Base |
| :--- | :--- | :--- | :--- |
| `manifest/` | [`0b1000/manifest-sun8i-t153`](https://github.com/0b1000/manifest-sun8i-t153) | [`main`](https://github.com/0b1000/manifest-sun8i-t153/tree/main) | — |
| `src/linux/` | [`0b1000/linux-sun8i-t153`](https://github.com/0b1000/linux-sun8i-t153) | [`sun8i-t153/7.3`](https://github.com/0b1000/linux-sun8i-t153/tree/sun8i-t153/7.3) | [`v7.3.11`](https://github.com/gregkh/linux/tree/v7.3.11) |
| `src/u-boot/` | [`0b1000/u-boot-sun8i-t153`](https://github.com/0b1000/u-boot-sun8i-t153) | [`sun8i-t153/2026.10`](https://github.com/0b1000/u-boot-sun8i-t153/tree/sun8i-t153/2026.10) | [`v2026.10`](https://github.com/u-boot/u-boot/tree/v2026.10) |
| `ext/buildroot/` | [`0b1000/buildroot-sun8i-t153`](https://github.com/0b1000/buildroot-sun8i-t153) | [`main`](https://github.com/0b1000/buildroot-sun8i-t153/tree/main) | — |
| `ext/armbian/` | [`0b1000/armbian-sun8i-t153`](https://github.com/0b1000/armbian-sun8i-t153) | [`main`](https://github.com/0b1000/armbian-sun8i-t153/tree/main) | — |
| `src/zephyr/` | [`0b1000/zephyr-sun8i-t153`](https://github.com/0b1000/zephyr-sun8i-t153) | [`sun8i-t153/4.5`](https://github.com/0b1000/zephyr-sun8i-t153/tree/sun8i-t153/4.5) | [`v4.5.1`](https://github.com/zephyrproject-rtos/zephyr/tree/v4.5.1) |

### Upstream Frameworks (`default,upstream`, read-only)

| Path | Repository | Tag |
| :--- | :--- | :--- |
| `upstream/buildroot/` | [`buildroot/buildroot`](https://github.com/buildroot/buildroot) | [`2026.08.3`](https://github.com/buildroot/buildroot/tree/2026.08.3) |
| `upstream/armbian-build/` | [`armbian/build`](https://github.com/armbian/build) | [`v26.11.0-trunk.176`](https://github.com/armbian/build/tree/v26.11.0-trunk.176) |

### Pinned Dependencies (`default,upstream`, read-only)

Pinned to `src/zephyr/west.yml` SHAs for Zephyr `v4.5.1`.

| Path | Repository | SHA |
| :--- | :--- | :--- |
| `upstream/zephyr-modules/modules/lib/open-amp/` | [`zephyrproject-rtos/open-amp`](https://github.com/zephyrproject-rtos/open-amp) | [`01032a8a`](https://github.com/zephyrproject-rtos/open-amp/tree/01032a8a7bdfdd541686f5dfa3671e602b9fcbff) |
| `upstream/zephyr-modules/modules/hal/libmetal/` | [`zephyrproject-rtos/libmetal`](https://github.com/zephyrproject-rtos/libmetal) | [`77237e97`](https://github.com/zephyrproject-rtos/libmetal/tree/77237e9748212796a8f93a33689ce935fb9c81c2) |

### Output Directory (`out/`)

- `out/buildroot/`, `out/linux/`, `out/u-boot/`, `out/zephyr/` hold component build trees and artifacts (`amp_rv0.bin` lives in `out/zephyr/amp_rv0.bin`).
- `out/images/` provides convenience symlinks: `buildroot -> ../buildroot/images`, `armbian -> ../../upstream/armbian-build/output/images`, `amp_rv0.bin -> ../zephyr/amp_rv0.bin`.

## Serial Consoles

- **Linux `UART0`** (`PB9` / `PB10`): 115200 8N1
- **Zephyr E907 `UART2`** (`PB0` / `PB1`): 115200 8N1

When multiple USB-to-serial adapters are connected, `/dev/ttyACM*` numbering may swap; always prefer `/dev/serial/by-id/`.
