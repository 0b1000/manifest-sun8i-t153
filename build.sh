#!/usr/bin/env bash
set -euo pipefail

# Unified lifecycle manager for the Allwinner T153 (sun8i-t153) /
# Alientek ATK-DLT153S mainline workspace.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
MAINLINE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

MANIFEST_XML="${SCRIPT_DIR}/default.xml"

load_manifest_paths() {
  [[ -f "${MANIFEST_XML}" ]] || { echo "ERROR: Missing ${MANIFEST_XML}" >&2; exit 1; }
  local content tag name rel var
  content="$(<"${MANIFEST_XML}")"
  # Strip XML comments (<!-- ... -->)
  while [[ "${content}" == *"<!--"*"-->"* ]]; do
    content="${content%%<!--*}${content#*-->}"
  done
  # Parse each <project ...> tag (handles multiline attributes and any order)
  while [[ "${content}" =~ \<project[[:space:]]([^>]*) ]]; do
    tag="${BASH_REMATCH[1]}"
    content="${content#*"${BASH_REMATCH[0]}"}"
    name=""
    rel=""
    [[ "${tag}" =~ (^|[[:space:]])name=\"([^\"]+)\" ]] && name="${BASH_REMATCH[2]}"
    [[ "${tag}" =~ (^|[[:space:]])path=\"([^\"]+)\" ]] && rel="${BASH_REMATCH[2]}"
    if [[ -n "${name}" && -n "${rel}" ]]; then
      if [[ "${rel}" == /* || "/${rel}/" == */../* ]]; then
        echo "ERROR: unsafe path '${rel}' for project '${name}' in ${MANIFEST_XML}" >&2
        exit 1
      fi
      case "${name}" in
        linux-sun8i-t153)         LINUX_DIR="${MAINLINE_DIR}/${rel}" ;;
        u-boot-sun8i-t153)        UBOOT_DIR="${MAINLINE_DIR}/${rel}" ;;
        buildroot)                BR2_DIR="${MAINLINE_DIR}/${rel}" ;;
        buildroot-sun8i-t153)     BR2_EXT_DIR="${MAINLINE_DIR}/${rel}" ;;
        build)                    ARMBIAN_DIR="${MAINLINE_DIR}/${rel}" ;;
        armbian-sun8i-t153)       ARMBIAN_EXT_DIR="${MAINLINE_DIR}/${rel}" ;;
        zephyr-sun8i-t153)        ZEPHYR_DIR="${MAINLINE_DIR}/${rel}" ;;
      esac
    fi
  done
  for var in LINUX_DIR UBOOT_DIR BR2_DIR BR2_EXT_DIR ARMBIAN_DIR ARMBIAN_EXT_DIR ZEPHYR_DIR; do
    [[ -n "${!var:-}" ]] || { echo "ERROR: Failed to resolve ${var} from ${MANIFEST_XML}" >&2; exit 1; }
  done
}

load_manifest_paths
ZEPHYR_MOD_DIR="${MAINLINE_DIR}/upstream/zephyr-modules"

# Load optional git-ignored local overrides (e.g. PXE_*, OUT_DIR, toolchain paths)
# before applying defaults so ${VAR:-...} in .env.local preserves CLI overrides.
if [[ -f "${SCRIPT_DIR}/.env.local" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/.env.local"
elif [[ -f "${MAINLINE_DIR}/.env.local" ]]; then
  # shellcheck disable=SC1091
  source "${MAINLINE_DIR}/.env.local"
fi

OUT_DIR="${OUT_DIR:-${MAINLINE_DIR}/out}"
JOBS="${JOBS:-$(nproc)}"

LINUX_NAME="$(basename "${LINUX_DIR}")"
UBOOT_NAME="$(basename "${UBOOT_DIR}")"
BR2_OUT="${BR2_OUT:-${OUT_DIR}/buildroot}"
LINUX_OUT="${LINUX_OUT:-${OUT_DIR}/${LINUX_NAME}}"
UBOOT_OUT="${UBOOT_OUT:-${OUT_DIR}/${UBOOT_NAME}}"
ZEPHYR_OUT="${ZEPHYR_OUT:-${OUT_DIR}/zephyr}"

ZEPHYR_VENV="${ZEPHYR_VENV:-${HOME}/.local/share/zephyr-venv}"
ZEPHYR_SDK_INSTALL_DIR="${ZEPHYR_SDK_INSTALL_DIR:-${HOME}/.local/opt/zephyr-sdk-1.0.1}"

BR2_MODE="${BR2_MODE:-local}"
UART0_DEV="${UART0_DEV:-}"
UART2_DEV="${UART2_DEV:-}"
SERIAL_BAUD="${SERIAL_BAUD:-115200}"
SERIAL_MAX_BAUD="${SERIAL_MAX_BAUD:-4000000}"
SERIAL_LOGIN_USER="${SERIAL_LOGIN_USER:-root}"
SERIAL_LOGIN_PASS="${SERIAL_LOGIN_PASS:-}"
PXE_SSH_HOST="${PXE_SSH_HOST:-}"
PXE_SERVER_IP="${PXE_SERVER_IP:-}"
PXE_TFTP_DIR="${PXE_TFTP_DIR:-}"
PXE_NFS_DIR="${PXE_NFS_DIR:-}"
PXE_KERNEL_SRC="${PXE_KERNEL_SRC:-auto}"
PXE_USE_SUDO="${PXE_USE_SUDO:-1}"

# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
# shellcheck source=scripts/repo.sh
source "${SCRIPT_DIR}/scripts/repo.sh"
# shellcheck source=scripts/kernel.sh
source "${SCRIPT_DIR}/scripts/kernel.sh"
# shellcheck source=scripts/uboot.sh
source "${SCRIPT_DIR}/scripts/uboot.sh"
# shellcheck source=scripts/buildroot.sh
source "${SCRIPT_DIR}/scripts/buildroot.sh"
# shellcheck source=scripts/armbian.sh
source "${SCRIPT_DIR}/scripts/armbian.sh"
# shellcheck source=scripts/zephyr.sh
source "${SCRIPT_DIR}/scripts/zephyr.sh"
# shellcheck source=scripts/xfel.sh
source "${SCRIPT_DIR}/scripts/xfel.sh"
# shellcheck source=scripts/pxe.sh
source "${SCRIPT_DIR}/scripts/pxe.sh"
# shellcheck source=scripts/serial.sh
source "${SCRIPT_DIR}/scripts/serial.sh"
# shellcheck source=scripts/doctor.sh
source "${SCRIPT_DIR}/scripts/doctor.sh"

usage_kernel() {
  cat <<EOF
Usage: ./build.sh kernel <action> [args...]

  build                     Configure (sunxi_defconfig + linux.fragment) and build zImage/DTBs/modules
  make [--] [args...]       Run make in ${LINUX_NAME} with ARCH/CROSS_COMPILE/O preset
  check                     Run scripts/checkpatch.pl --strict against base tag
  clean                     Remove out/${LINUX_NAME}
EOF
}

usage_uboot() {
  cat <<EOF
Usage: ./build.sh uboot <action> [args...]

  build                     Configure (defconfig) and build SPL/Proper/FIT
  make [--] [args...]       Run make in ${UBOOT_NAME} with ARCH/CROSS_COMPILE/O preset
  check                     Run scripts/checkpatch.pl against base tag
  clean                     Remove out/${UBOOT_NAME}
EOF
}

usage_buildroot() {
  cat <<EOF
Usage: ./build.sh buildroot <action> [args...]

  build [--mode local|tar]  Configure and build Buildroot (default: BR2_MODE or local)
  make [--mode local|tar] [--] [args...]
                            Run make in $(basename "${BR2_DIR}") with O/BR2_EXTERNAL preset
                            (default: BR2_MODE or local; 'tar' omits local.mk)
  clean                     Remove out/buildroot
EOF
}

usage_armbian() {
  cat <<EOF
Usage: ./build.sh armbian <action> [args...]

  build [all|kernel|uboot]  Build Armbian image or .deb packages (default: all)
  exec [--] <args...>       Run ./compile.sh <args...> in $(basename "${ARMBIAN_DIR}")
                            with USERPATCHES_PATH=$(basename "${ARMBIAN_EXT_DIR}")
EOF
}

usage_zephyr() {
  cat <<'EOF'
Usage: ./build.sh zephyr <action> [args...]

  build [rpmsg|hello|expansion|all|<app-dir>]
                            Build Zephyr E907 target(s); rpmsg/<app-dir> strips -> out/zephyr/amp_rv0.bin
                            (default: ZEPHYR_APP_SRC if set, else rpmsg)
  menuconfig [rpmsg|hello|expansion|<app-dir>]
                            Open Zephyr Kconfig menuconfig (auto-configures if needed)
  clean                     Remove out/zephyr
EOF
}

usage_repo() {
  cat <<'EOF'
Usage: ./build.sh repo <action>

  status                    Show git status across all writable repositories
  check                     Run checkpatch on Linux (--strict) and U-Boot
  export                    Export Linux/U-Boot patches to br2 and armbian external repos
EOF
}

usage_xfel() {
  cat <<'EOF'
Usage: ./build.sh xfel <action> [args...]

  enter [--baud R]          Auto-enter FEL via UART0 (FEL / U-Boot / Linux)
  ram [--baud R]            Auto-enter FEL, load DDR4 via xfel, bootz, and wait login:
  flash [-y|--yes] [--baud R] [all|spl|uboot|env|ubi|boot|rootfs]
                            Flash SPI-NAND partition or UBI volume via xfel (default: all)
                            ('boot'/'rootfs' update only that UBI volume and preserve 'data')

Note: 'ram' and 'flash' read only from ${BR2_OUT}/images/ (rebuild via './build.sh buildroot ...').
EOF
}

usage_pxe() {
  cat <<'EOF'
Usage: ./build.sh pxe <action> [args...]

  deploy [-y|--yes] [--kernel-src auto|linux|buildroot] [all|tftp|nfs]
                            Deploy TFTP/PXE/NFS assets via manifest/.env.local (default: all)
  boot [--baud R]           Execute DHCP + PXE (pxelinux.cfg/default) + NFSv3 boot over UART0
EOF
}

usage_serial() {
  cat <<'EOF'
Usage: ./build.sh serial <action> [args...]

  uart0 [--baud R]          Interactive pyserial console on UART0_DEV (default: SERIAL_BAUD)
  uart2 [--baud R]          Interactive pyserial console on UART2_DEV (default: SERIAL_BAUD)
  wait  <uart0|uart2> <pat> [--pattern P] [--timeout S] [--baud R]
                            Stream serial output until pattern matches (exit 0/1)
  exec  <uart0|uart2> <cmd> [--wait P] [--timeout S] [--baud R]
                            Send command(s) and wait for prompt/pattern (default: '=> ' or '# ')
  send  <uart0|uart2> <local-file> [remote-path] [options]
                            Send file via ZMODEM (auto-negotiates max baud, restores --baud)
  recv  <uart0|uart2> <remote-file> [local-path] [options]
                            Receive file via ZMODEM (auto-negotiates max baud, restores --baud)

ZMODEM options: --baud R (SERIAL_BAUD) | --max-baud R (SERIAL_MAX_BAUD) | --no-auto-baud | --timeout S (60) | --escape | --no-verify
Interactive hotkeys: Ctrl-] or Ctrl-A Ctrl-X quit | Ctrl-A Ctrl-A send Ctrl-A | Ctrl-A Ctrl-H help
EOF
}

usage() {
  local topic="${1:-}"
  case "${topic}" in
    kernel)     usage_kernel; return 0 ;;
    uboot)      usage_uboot; return 0 ;;
    buildroot)  usage_buildroot; return 0 ;;
    armbian)    usage_armbian; return 0 ;;
    zephyr)     usage_zephyr; return 0 ;;
    repo)       usage_repo; return 0 ;;
    xfel)       usage_xfel; return 0 ;;
    pxe)        usage_pxe; return 0 ;;
    serial)     usage_serial; return 0 ;;
    "") ;;
    *)          die "Unknown help topic '${topic}'" ;;
  esac

  cat <<'EOF'
Usage: ./build.sh <object> <action> [args...]

Components:
  kernel    build | make [--] [args...] | check | clean
  uboot     build | make [--] [args...] | check | clean
  buildroot build [--mode local|tar] | make [--mode local|tar] [--] [args...] | clean
  armbian   build [all|kernel|uboot] | exec [--] <compile.sh args...>
  zephyr    build [rpmsg|hello|expansion|all|<app-dir>] | menuconfig [target] | clean

Workspace & Devices:
  repo      status | check | export
  xfel      enter [--baud R] | ram [--baud R] | flash [-y] [--baud R] [all|spl|uboot|env|ubi|boot|rootfs]
  pxe       deploy [-y] [--kernel-src S] [all|tftp|nfs] | boot [--baud R]
  serial    uart0|uart2 [--baud R] | wait <dev> <pat> | exec <dev> <cmd> | send|recv <dev> ...
  doctor                    Read-only environment readiness check

Shortcuts:
  all                       Build zephyr (ZEPHYR_APP_SRC or rpmsg) and buildroot (BR2_MODE or local)
  clean                     Remove kernel, uboot, buildroot, and zephyr build outputs
  help [object]             Show this help message or per-object help

Precedence: CLI flag > env var > manifest/.env.local > built-in default

Environment variables (defaults in manifest/.env.local):
  OUT_DIR, JOBS, CROSS_COMPILE, BR2_MODE (local|tar), BR2_SUN8I_T153_E907_FW,
  ZEPHYR_VENV, ZEPHYR_SDK_INSTALL_DIR, ZEPHYR_APP_SRC, XFEL_BIN, BR2_OUT, LINUX_OUT, UBOOT_OUT, ZEPHYR_OUT,
  UART0_DEV, UART2_DEV, SERIAL_BAUD (115200), SERIAL_MAX_BAUD (4000000),
  SERIAL_LOGIN_USER (root), SERIAL_LOGIN_PASS,
  PXE_SSH_HOST, PXE_SERVER_IP, PXE_TFTP_DIR,
  PXE_NFS_DIR, PXE_KERNEL_SRC (auto|linux|buildroot), PXE_USE_SUDO
EOF
}

cmd_all() {
  # Run Zephyr in a subshell so ZEPHYR_VENV/bin (cmake >= 4.0) does not leak
  # into Buildroot's check-host-cmake.sh and trigger a host-cmake rebuild.
  (zephyr_build) && buildroot_build
}

cmd_clean_all() {
  kernel_clean
  uboot_clean
  buildroot_clean
  zephyr_clean
}

main() {
  local cmd="${1:-help}"
  shift || true
  case "${cmd}" in
    kernel)          cmd_kernel "$@" ;;
    uboot)           cmd_uboot "$@" ;;
    buildroot)       cmd_buildroot "$@" ;;
    armbian)         cmd_armbian "$@" ;;
    zephyr)          cmd_zephyr "$@" ;;
    repo)            cmd_repo "$@" ;;
    xfel)            cmd_xfel "$@" ;;
    pxe)             cmd_pxe "$@" ;;
    serial)          cmd_serial "$@" ;;
    doctor)          cmd_doctor "$@" ;;
    all)             cmd_all "$@" ;;
    clean)           cmd_clean_all "$@" ;;
    help|-h|--help)  usage "$@" ;;
    *)               usage >&2; die "Unknown command: ${cmd}" ;;
  esac
}

main "$@"
