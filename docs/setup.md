# Host Environment Setup (Ubuntu 22.04.5 LTS)

Single source of truth for host packages, toolchains, and flashing utilities used across the **Allwinner T153 (`sun8i-t153`) / Alientek ATK-DLT153S-NAND** repositories. Package names below are verified on **Ubuntu 22.04.5 LTS (`jammy`)** and may differ on other Debian/Ubuntu releases.

## 1. Common Base Packages

Install the shared tools used by `git-repo` and multiple component builds (plus `sudo` if not already present on minimal containers):

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  git repo build-essential bc bison flex libssl-dev libncurses-dev \
  device-tree-compiler python3 python3-dev perl rsync cpio wget curl \
  xz-utils gzip openssh-client sudo
```

- If `repo` is unavailable in your distro archive, download the launcher script from `https://storage.googleapis.com/git-repo-downloads/repo`.
- Configure GitHub SSH keys before using `dev.xml` (SSH push access); `default.xml` uses HTTPS and does not require SSH.

## 2. ARMv7 Toolchain & `xfel`

### ARMv7 Cross-Compiler (Kernel / U-Boot)

- **Quick standalone builds**: install the distro toolchain:

  ```bash
  sudo apt-get install -y --no-install-recommends gcc-arm-linux-gnueabihf
  ```

- **Reproducible builds (matching Buildroot/Armbian images)**: reuse the prebuilt **Arm GNU Toolchain `14.2.rel1`** (`arm-none-linux-gnueabihf-`) that Buildroot downloads automatically under `out/buildroot-mainline/host/bin/` (see [buildroot.md](buildroot.md)).

### `xfel` (RAM Boot & SPI-NAND Flashing)

Build directly from upstream (T153 / `atk-dlt153s` support is already merged):

```bash
sudo apt-get install -y --no-install-recommends libusb-1.0-0-dev
git clone https://github.com/xboot/xfel.git
make -C xfel
install -Dm755 xfel/xfel "$HOME/.local/bin/xfel"
```

Ensure `"$HOME/.local/bin"` is in `PATH`, or invoke `./xfel/xfel` directly.

## 3. Per-Component Extra Packages

Install only the additional packages needed for the component(s) you build (on top of Section 1):

- **Linux Kernel**:
  ```bash
  sudo apt-get install -y --no-install-recommends libelf-dev lzop u-boot-tools
  ```
- **U-Boot**:
  ```bash
  sudo apt-get install -y --no-install-recommends \
    swig python3-setuptools python3-pyelftools libfdt-dev \
    libgnutls28-dev uuid-dev pkg-config
  ```
- **Buildroot**:
  ```bash
  sudo apt-get install -y --no-install-recommends unzip file patch sed libusb-1.0-0-dev
  ```
- **Armbian**:
  `compile.sh` checks and installs most dependencies automatically (native mode `PREFER_DOCKER=no`). Ensure ~20 GiB+ free disk space.

## 4. Zephyr E907 Setup

The current Zephyr port (see [Workspace Layout](../README.md#workspace-layout)) requires **Python `>= 3.12`**, **CMake `>= 3.28.0`**, **Ninja**, and **Zephyr SDK `1.0.1`** (`riscv64-zephyr-elf` GCC `14.3.0`). Run once on a fresh Debian/Ubuntu host from the project root (substitute the matching archive for non-`x86_64` hosts):

```bash
# 1. Extra host packages (on top of Section 1; ensure Python >= 3.12)
sudo apt-get install -y --no-install-recommends \
  cmake ninja-build gperf ccache dfu-util python3-venv python3-pip libffi-dev

# 2. Python virtual environment + west + CMake >= 3.28 + Zephyr base dependencies
python3 -m venv "$HOME/.local/share/zephyr-venv"
"$HOME/.local/share/zephyr-venv/bin/pip" install -U pip "cmake>=3.28" \
  -r zephyr-*/scripts/requirements-base.txt

# 3. Zephyr SDK 1.0.1 (minimal bundle + riscv64-zephyr-elf toolchain only)
mkdir -p "$HOME/.local/opt"
wget -P "$HOME/.local/opt" \
  https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v1.0.1/zephyr-sdk-1.0.1_linux-x86_64_minimal.tar.xz
tar -xf "$HOME/.local/opt/zephyr-sdk-1.0.1_linux-x86_64_minimal.tar.xz" -C "$HOME/.local/opt"
(cd "$HOME/.local/opt/zephyr-sdk-1.0.1" && ./setup.sh -t riscv64-zephyr-elf -c)
```

> If your distro's default `python3` is older than `3.12`, invoke `python3.12 -m venv ...` (or install Python `3.12` via `deadsnakes` / `pyenv`). Pass `-h` to `./setup.sh` only if you also need the SDK's standalone host tools.

Then proceed to [zephyr.md](zephyr.md) for environment variables, builds, expansion header overlays, and RPMsg verification.

## 5. Review, Schema & On-Board Verification Tools (Optional)

Install these when running mainline quality gates (`dt_binding_check`, `dtbs_check`, `C=1`, `spdxcheck.py`, `shellcheck`) or serial console tests:

```bash
# Static analysis, SPDX check, shell linting, and serial access
sudo apt-get install -y --no-install-recommends \
  sparse shellcheck python3-ply python3-yaml python3-serial picocom

# Optional: cross-compile ARM64 sunxi targets when checking shared U-Boot code
sudo apt-get install -y --no-install-recommends gcc-aarch64-linux-gnu

# DT schema validation (dt-validate / dt-doc-validate / dt-mk-schema)
pip install --user dtschema yamllint
```

- Grant serial port access (e.g., `/dev/ttyACM0`) and re-login:
  ```bash
  sudo usermod -aG dialout "$USER"
  ```
- Note: on PEP 668 externally-managed Python environments, install `dtschema` and `yamllint` into a dedicated venv instead of `--user`.
