#!/usr/bin/env bash
set -euo pipefail

# Unified lifecycle manager for the Allwinner T153 (sun8i-t153) /
# Alientek ATK-DLT153S-NAND mainline workspace.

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
        br2-sun8i-t153)           BR2_EXT_DIR="${MAINLINE_DIR}/${rel}" ;;
        armbian-build-sun8i-t153) ARMBIAN_DIR="${MAINLINE_DIR}/${rel}" ;;
        zephyr-sun8i-t153)        ZEPHYR_DIR="${MAINLINE_DIR}/${rel}" ;;
      esac
    fi
  done
  for var in LINUX_DIR UBOOT_DIR BR2_DIR BR2_EXT_DIR ARMBIAN_DIR ZEPHYR_DIR; do
    [[ -n "${!var:-}" ]] || { echo "ERROR: Failed to resolve ${var} from ${MANIFEST_XML}" >&2; exit 1; }
  done
}

load_manifest_paths
ZEPHYR_MOD_DIR="${MAINLINE_DIR}/zephyr-modules"

# Load optional git-ignored local overrides (e.g. NET_*, OUT_DIR, toolchain paths)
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
BR2_OUT="${BR2_OUT:-${OUT_DIR}/buildroot-mainline}"
LINUX_OUT="${LINUX_OUT:-${OUT_DIR}/${LINUX_NAME}}"
UBOOT_OUT="${UBOOT_OUT:-${OUT_DIR}/${UBOOT_NAME}}"

ZEPHYR_VENV="${ZEPHYR_VENV:-${HOME}/.local/share/zephyr-venv}"
ZEPHYR_SDK_INSTALL_DIR="${ZEPHYR_SDK_INSTALL_DIR:-${HOME}/.local/opt/zephyr-sdk-1.0.1}"

BR2_MODE="${BR2_MODE:-local}"
UART0_DEV="${UART0_DEV:-}"
UART2_DEV="${UART2_DEV:-}"
SERIAL_LOGIN_USER="${SERIAL_LOGIN_USER:-root}"
SERIAL_LOGIN_PASS="${SERIAL_LOGIN_PASS:-}"
NET_SSH_HOST="${NET_SSH_HOST:-}"
NET_SERVER_IP="${NET_SERVER_IP:-}"
NET_TFTP_DIR="${NET_TFTP_DIR:-}"
NET_TFTP_PREFIX="${NET_TFTP_PREFIX:-t153}"
NET_NFS_DIR="${NET_NFS_DIR:-}"
NET_KERNEL_SRC="${NET_KERNEL_SRC:-auto}"
NET_USE_SUDO="${NET_USE_SUDO:-1}"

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
# shellcheck source=scripts/netboot.sh
source "${SCRIPT_DIR}/scripts/netboot.sh"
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

  build                     Configure (defconfig + uboot.fragment) and build SPL/Proper/FIT
  make [--] [args...]       Run make in ${UBOOT_NAME} with ARCH/CROSS_COMPILE/O preset
  check                     Run scripts/checkpatch.pl against base tag
  clean                     Remove out/${UBOOT_NAME}
EOF
}

usage_buildroot() {
  cat <<EOF
Usage: ./build.sh buildroot <action> [args...]

  build [local|tar]         Configure and build Buildroot (default: local via local.mk)
  make [--] [args...]       Run make in $(basename "${BR2_DIR}") with O/BR2_EXTERNAL preset
                            (attaches local.mk by default; set BR2_MODE=tar to omit)
  clean                     Remove out/buildroot-mainline
EOF
}

usage_armbian() {
  cat <<EOF
Usage: ./build.sh armbian <action> [args...]

  build [all|kernel|uboot]  Build Armbian image or .deb packages (default: all)
  exec [--] <args...>       Run ./compile.sh <args...> in $(basename "${ARMBIAN_DIR}")
EOF
}

usage_zephyr() {
  cat <<'EOF'
Usage: ./build.sh zephyr <action> [args...]

  build [rpmsg|hello|expansion|all|<app-dir>]
                            Build Zephyr E907 target(s); rpmsg/<app-dir> strips -> out/amp_rv0.bin
                            (default: ZEPHYR_APP_SRC if set, else rpmsg)
  menuconfig [rpmsg|hello|expansion|<app-dir>]
                            Open Zephyr Kconfig menuconfig (auto-configures if needed)
  clean                     Remove out/zephyr-atk-*, amp_rv0.bin, and expansion.*
EOF
}

usage_repo() {
  cat <<'EOF'
Usage: ./build.sh repo <action>

  status                    Show git status across all writable repositories
  check                     Run checkpatch on Linux (--strict) and U-Boot
  export                    Export Linux/U-Boot patches to br2 and armbian-build
EOF
}

usage_xfel() {
  cat <<'EOF'
Usage: ./build.sh xfel <action> [args...]

  enter [baud]              Auto-enter FEL via UART0 (FEL / U-Boot / Linux)
  ram [--baud R]            Auto-enter FEL, load DDR4 via xfel, bootz, and wait login:
  flash [-y|--yes] [all|spl|uboot|env|kernel|ubi]
                            Flash SPI-NAND partition(s) via xfel (default: all)
EOF
}

usage_net() {
  cat <<'EOF'
Usage: ./build.sh net <action> [args...]

  deploy [-y|--yes] [all|tftp|nfs]
                            Deploy TFTP/NFS assets via manifest/.env.local (default: all)
  boot [--baud R]           Execute DHCP + TFTP + NFSv3 boot over UART0
EOF
}

usage_serial() {
  cat <<'EOF'
Usage: ./build.sh serial <action> [args...]

  uart0 [baud]              Interactive pyserial console on UART0_DEV (default: 115200)
  uart2 [baud]              Interactive pyserial console on UART2_DEV (default: 115200)
  wait  <uart0|uart2> <pat> [--pattern P] [--timeout S] [--baud R]
                            Stream serial output until pattern matches (exit 0/1)
  exec  <uart0|uart2> <cmd> [--wait P] [--timeout S] [--baud R]
                            Send command(s) and wait for prompt/pattern (default: '=> ' or '# ')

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
    net)        usage_net; return 0 ;;
    serial)     usage_serial; return 0 ;;
    "") ;;
    *)          die "Unknown help topic '${topic}'" ;;
  esac

  cat <<'EOF'
Usage: ./build.sh <object> <action> [args...]

Components:
  kernel    build | make [--] [args...] | check | clean
  uboot     build | make [--] [args...] | check | clean
  buildroot build [local|tar] | make [--] [args...] | clean
  armbian   build [all|kernel|uboot] | exec [--] <compile.sh args...>
  zephyr    build [rpmsg|hello|expansion|all|<app-dir>] | menuconfig [target] | clean

Workspace & Devices:
  repo      status | check | export
  xfel      enter [baud] | ram [--baud R] | flash [-y] [all|spl|uboot|env|kernel|ubi]
  net       deploy [-y] [all|tftp|nfs] | boot [--baud R]
  serial    uart0 [baud] | uart2 [baud] | wait <dev> <pat> | exec <dev> <cmd>
  doctor                    Read-only, privacy-safe environment readiness check

Shortcuts:
  all                       Build zephyr (ZEPHYR_APP_SRC or rpmsg) and buildroot (local)
  clean                     Remove kernel, uboot, buildroot, and zephyr build outputs
  help [object]             Show this help message or per-object help

Overridable environment variables:
  OUT_DIR, JOBS, CROSS_COMPILE, BR2_MODE (local|tar),
  ZEPHYR_VENV, ZEPHYR_SDK_INSTALL_DIR, ZEPHYR_APP_SRC, XFEL_BIN, BR2_OUT, LINUX_OUT, UBOOT_OUT,
  UART0_DEV, UART2_DEV, SERIAL_LOGIN_USER, SERIAL_LOGIN_PASS,
  NET_SSH_HOST, NET_SERVER_IP, NET_TFTP_DIR, NET_TFTP_PREFIX,
  NET_NFS_DIR, NET_KERNEL_SRC (auto|linux|buildroot), NET_USE_SUDO
EOF
}

cmd_all() {
  # Run Zephyr in a subshell so ZEPHYR_VENV/bin (cmake >= 4.0) does not leak
  # into Buildroot's check-host-cmake.sh and trigger a host-cmake rebuild.
  (zephyr_build) && buildroot_build local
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
    net)             cmd_net "$@" ;;
    serial)          cmd_serial "$@" ;;
    doctor)          cmd_doctor "$@" ;;
    all)             cmd_all "$@" ;;
    clean)           cmd_clean_all "$@" ;;
    help|-h|--help)  usage "$@" ;;
    *)               usage >&2; die "Unknown command: ${cmd}" ;;
  esac
}

main "$@"
