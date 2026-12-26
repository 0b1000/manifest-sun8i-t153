# manifest-sun8i-t153

`git-repo` manifests and documentation hub for the **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S-NAND** 100% open-source mainline port. All code, bindings, and patch series are expected to meet upstream mainline submission standards.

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
| `<zephyr-dir>/boards/alientek/atk_dlt153s_nand/doc/index.rst` | Zephyr E907 board docs | Board features, shared memory map, and expansion header pin/CCU/IRQ table |
| `<zephyr-dir>/samples/boards/alientek/atk_dlt153s_nand/rpmsg_echo/README.rst` | OpenAMP RPMsg sample | Minimal bidirectional echo sample reference |

## Quick Lifecycle CLI (`./build.sh`)

After syncing the workspace (and completing [`docs/setup.md`](docs/setup.md)), you can manage all components through `./build.sh` (symlinked to the workspace root):

```bash
./build.sh help                     # List all objects/actions and env overrides
./build.sh help serial              # Per-object help (kernel|uboot|buildroot|armbian|zephyr|repo|xfel|net|serial)
./build.sh repo status              # git status across all 6 writable repos
./build.sh repo check               # Linux checkpatch --strict & U-Boot checkpatch
./build.sh repo export              # Export Linux/U-Boot patches to br2 and armbian-build
./build.sh kernel build             # Build Linux zImage/DTBs/modules (also: make/check/clean)
./build.sh kernel make menuconfig   # Pass any make args with ARCH/CROSS_COMPILE/O preset
./build.sh uboot make savedefconfig # Same make passthrough for U-Boot
./build.sh buildroot build local    # Buildroot + local.mk (or 'tar' for tarball mode)
./build.sh buildroot make uboot-reconfigure
./build.sh armbian build all        # Armbian TF image (or 'kernel' / 'uboot'; also: exec <args...>)
./build.sh zephyr build rpmsg       # Zephyr E907 rpmsg_echo -> out/amp_rv0.bin
./build.sh xfel enter               # Auto-enter FEL via UART0 (U-Boot/Linux shell)
./build.sh xfel ram                 # Safe DDR4 RAM-only boot via xfel + UART0 (auto-FEL -> login:)
./build.sh xfel flash kernel        # Flash single partition (all|spl|uboot|env|kernel|ubi)
./build.sh net deploy tftp          # Deploy TFTP/NFS assets (all|tftp|nfs)
./build.sh net boot                 # Execute DHCP+TFTP+NFSv3 boot over UART0
./build.sh serial uart0             # Open pyserial UART0 console (or 'uart2')
./build.sh serial exec uart0 "uname -a"  # Non-interactive command (also: 'wait <dev> <pat>')
./build.sh doctor                   # Read-only, privacy-safe environment readiness check
./build.sh all                      # Shortcut: buildroot build local && zephyr build rpmsg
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

Removes `clone-depth="1"` on all 6 writable repositories and tags them with `groups="dev"` and `dest-branch` (keeping upstream `buildroot` and `zephyr-modules` read-only):

```bash
mkdir t153-mainline && cd t153-mainline
repo init -u ssh://git@github.com/0b1000/manifest-sun8i-t153.git -b main -m dev.xml
repo sync -j4

# Check status across writable repos only
repo forall -g dev -p -c 'git status -s'

# Switch to local tracking branches matching each dest-branch
repo forall -g dev -p -c 'git checkout -B "$REPO_RREV" "github/$REPO_RREV"'

# Export Linux/U-Boot patches to br2 and armbian-build
./build.sh repo export

# Push all writable repos back to GitHub
repo forall -g dev -p -c 'git push github "HEAD:$REPO_RREV"'
```

Optional upstream remotes for rebasing:

```bash
git -C <linux-dir> remote add upstream https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
git -C <u-boot-dir> remote add upstream https://source.denx.de/u-boot/u-boot.git
git -C <armbian-build-dir> remote add upstream https://github.com/armbian/build.git
```

## Workspace Layout

| Path | Repository | Branch / Tag | Group |
| :--- | :--- | :--- | :--- |
| `manifest/` | `0b1000/manifest-sun8i-t153` | `main` (symlinks `README.md`, `docs/`, & helper into root) | `default,dev` |
| `linux-7.3/` | `0b1000/linux-sun8i-t153` | `sun8i-t153/7.3` | `default,dev` |
| `u-boot-2026.10/` | `0b1000/u-boot-sun8i-t153` | `sun8i-t153/2026.10` | `default,dev` |
| `br2-sun8i-t153-2025.02/` | `0b1000/br2-sun8i-t153` | `main` | `default,dev` |
| `armbian-build-26.5/` | `0b1000/armbian-build-sun8i-t153` | `sun8i-t153/26.5` | `default,dev` |
| `buildroot-2025.02/` | `buildroot.org/buildroot` (upstream) | `refs/tags/2025.02.20` | `default,upstream` |
| `zephyr-4.5/` | `0b1000/zephyr-sun8i-t153` | `sun8i-t153/4.5` (base `v4.5.1`) | `default,dev` |
| `zephyr-modules/` | `zephyrproject-rtos/{open-amp,libmetal}` (upstream) | `west.yml` SHAs | `default,upstream` |

## Serial Consoles

- **Linux `UART0`** (`PB9` / `PB10`): 115200 8N1
- **Zephyr E907 `UART2`** (`PB0` / `PB1`): 115200 8N1

When multiple USB-to-serial adapters are connected, `/dev/ttyACM*` numbering may swap; always prefer `/dev/serial/by-id/`.
