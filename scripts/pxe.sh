# shellcheck shell=bash

# TFTP/PXE/NFS deployment and U-Boot PXE boot helpers (sourced by build.sh).

resolve_pxe_kernel() {
  local dtb_name="sun8i-t153-atk-dlt153s.dtb"
  local linux_z="${LINUX_OUT}/arch/arm/boot/zImage"
  local linux_d="${LINUX_OUT}/arch/arm/boot/dts/allwinner/${dtb_name}"
  local br2_z="${BR2_OUT}/images/zImage"
  local br2_d="${BR2_OUT}/images/${dtb_name}"

  case "${PXE_KERNEL_SRC}" in
    linux)
      [[ -f "${linux_z}" && -f "${linux_d}" ]] || die "Missing ${linux_z} or ${linux_d}. Run './build.sh kernel build' first."
      PXE_ZIMAGE="${linux_z}"
      PXE_DTB="${linux_d}"
      ;;
    buildroot)
      [[ -f "${br2_z}" && -f "${br2_d}" ]] || die "Missing ${br2_z} or ${br2_d}. Run './build.sh buildroot build' first."
      PXE_ZIMAGE="${br2_z}"
      PXE_DTB="${br2_d}"
      ;;
    auto)
      if [[ -f "${linux_z}" && -f "${linux_d}" ]]; then
        PXE_ZIMAGE="${linux_z}"
        PXE_DTB="${linux_d}"
      elif [[ -f "${br2_z}" && -f "${br2_d}" ]]; then
        PXE_ZIMAGE="${br2_z}"
        PXE_DTB="${br2_d}"
      else
        die "No zImage/DTB found in ${LINUX_OUT} or ${BR2_OUT}/images. Run './build.sh kernel build' or './build.sh buildroot build'."
      fi
      ;;
    *)
      die "Unknown PXE_KERNEL_SRC '${PXE_KERNEL_SRC}' (expected: auto, linux, or buildroot)"
      ;;
  esac
}

validate_tftp_dir() {
  local dir="$1"
  [[ -n "${dir}" ]] || die "PXE_TFTP_DIR is required. See manifest/.env.local.example."
  [[ "${dir}" == /* && "${dir}" != *"'"* ]] || \
    die "PXE_TFTP_DIR must be an absolute path without single quotes: ${dir}"
}

validate_nfs_dir() {
  local dir="$1"
  [[ -n "${dir}" ]] || die "PXE_NFS_DIR is required. See manifest/.env.local.example."
  [[ "${dir}" == /* && "${dir}" != "/" && "${dir}" != */ && "${dir}" != *"'"* ]] || \
    die "PXE_NFS_DIR must be a dedicated absolute path without trailing slash or single quotes: ${dir}"
}

run_priv_cmd() {
  local use_sudo="$1"
  shift
  if [[ "${use_sudo}" == "1" ]]; then
    sudo -n "$@"
  else
    "$@"
  fi
}

nfs_extract_script() {
  # Single source of truth executed locally or over ssh (reads gzipped cpio from stdin).
  cat <<'EOF'
set -euo pipefail
dir="$1"
use_sudo="$2"
run_priv() { if [[ "${use_sudo}" == "1" ]]; then sudo -n "$@"; else "$@"; fi; }
tmp="${dir}.tmp.$$"
old="${dir}.old.$$"
cleanup() { run_priv rm -rf -- "${tmp}" >/dev/null 2>&1 || true; }
trap cleanup EXIT
run_priv mkdir -p -- "$(dirname -- "${dir}")"
run_priv rm -rf -- "${tmp}"
run_priv mkdir -m 0755 -- "${tmp}"
gzip -dc | run_priv cpio -D "${tmp}" -idmu --quiet
test -n "$(run_priv find "${tmp}" -mindepth 1 -maxdepth 1 -print -quit)"
if run_priv test -e "${dir}"; then
  run_priv mv -- "${dir}" "${old}"
  if ! run_priv mv -- "${tmp}" "${dir}"; then
    run_priv mv -- "${old}" "${dir}" || true
    exit 1
  fi
  run_priv rm -rf -- "${old}"
else
  run_priv mv -- "${tmp}" "${dir}"
fi
trap - EXIT
EOF
}

pxe_default_cfg() {
  local server_ip="${1:-<SERVER_IP>}"
  local nfs_dir="${2:-<NFS_DIR>}"
  cat <<EOF
default atk-dlt153s-pxe
prompt 0
timeout 1

label atk-dlt153s-pxe
  menu label Alientek ATK-DLT153S (PXE NFSv3)
  kernel zImage
  fdt sun8i-t153-atk-dlt153s.dtb
  append console=ttyS0,115200 root=/dev/nfs rw nfsroot=${server_ip}:${nfs_dir},nfsvers=3,tcp ip=dhcp
EOF
}

cmd_pxe_deploy() {
  local target="" assume_yes=0 kernel_src="${PXE_KERNEL_SRC:-auto}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)     assume_yes=1; shift ;;
      --kernel-src) kernel_src="${2:?missing value for --kernel-src}"; shift 2 ;;
      -*)           die "Unknown option '$1' for pxe deploy (expected: -y, --yes, --kernel-src auto|linux|buildroot)" ;;
      *)
        [[ -z "${target}" ]] || die "Unexpected argument '$1' for pxe deploy"
        target="$1"; shift
        ;;
    esac
  done
  target="${target:-all}"
  case "${target}" in
    all|tftp|nfs) ;;
    *) die "Unknown pxe deploy target '${target}' (expected: all, tftp, or nfs)" ;;
  esac

  if [[ "${target}" == "tftp" || "${target}" == "all" ]]; then
    validate_tftp_dir "${PXE_TFTP_DIR}"
    PXE_KERNEL_SRC="${kernel_src}" resolve_pxe_kernel
    local deploy_pxe=0 pxe_tmp=""
    if [[ -n "${PXE_SERVER_IP:-}" && -n "${PXE_NFS_DIR:-}" ]]; then
      validate_nfs_dir "${PXE_NFS_DIR}"
      deploy_pxe=1
      pxe_tmp="$(mktemp)"
      trap 'rm -f -- "${pxe_tmp}"' RETURN
      pxe_default_cfg "${PXE_SERVER_IP}" "${PXE_NFS_DIR}" > "${pxe_tmp}"
    fi
    echo "Deploying TFTP kernel/DTB:"
    echo "  zImage: ${PXE_ZIMAGE} ($(stat -c%s "${PXE_ZIMAGE}") bytes)"
    echo "  DTB:    ${PXE_DTB} ($(stat -c%s "${PXE_DTB}") bytes)"
    if (( deploy_pxe )); then
      echo "  PXE:    pxelinux.cfg/default"
    else
      echo "  PXE:    skipped (set PXE_SERVER_IP and PXE_NFS_DIR to generate pxelinux.cfg/default)"
    fi
    echo "  Target: ${PXE_SSH_HOST:+${PXE_SSH_HOST}:}${PXE_TFTP_DIR}/"

    if [[ -n "${PXE_SSH_HOST}" ]]; then
      local q_dir
      q_dir="'${PXE_TFTP_DIR}'"
      ssh "${PXE_SSH_HOST}" "bash -s -- ${q_dir} '${PXE_USE_SUDO}' '${deploy_pxe}'" <<'EOF'
set -euo pipefail
dir="$1"
use_sudo="$2"
deploy_pxe="$3"
mk() {
  if ! mkdir -p -- "$1" 2>/dev/null; then
    if [[ "${use_sudo}" == "1" ]]; then
      sudo -n mkdir -p -- "$1"
    else
      mkdir -p -- "$1"
    fi
  fi
}
mk "${dir}"
if [[ "${deploy_pxe}" == "1" ]]; then
  mk "${dir}/pxelinux.cfg"
fi
EOF
      scp "${PXE_ZIMAGE}" "${PXE_DTB}" "${PXE_SSH_HOST}:${PXE_TFTP_DIR}/"
      if (( deploy_pxe )); then
        scp "${pxe_tmp}" "${PXE_SSH_HOST}:${PXE_TFTP_DIR}/pxelinux.cfg/default"
      fi
    else
      if ! mkdir -p -- "${PXE_TFTP_DIR}" 2>/dev/null; then
        run_priv_cmd "${PXE_USE_SUDO}" mkdir -p -- "${PXE_TFTP_DIR}"
      fi
      if ! cp -f -- "${PXE_ZIMAGE}" "${PXE_DTB}" "${PXE_TFTP_DIR}/" 2>/dev/null; then
        run_priv_cmd "${PXE_USE_SUDO}" cp -f -- "${PXE_ZIMAGE}" "${PXE_DTB}" "${PXE_TFTP_DIR}/"
      fi
      if (( deploy_pxe )); then
        if ! mkdir -p -- "${PXE_TFTP_DIR}/pxelinux.cfg" 2>/dev/null; then
          run_priv_cmd "${PXE_USE_SUDO}" mkdir -p -- "${PXE_TFTP_DIR}/pxelinux.cfg"
        fi
        if ! cp -f -- "${pxe_tmp}" "${PXE_TFTP_DIR}/pxelinux.cfg/default" 2>/dev/null; then
          run_priv_cmd "${PXE_USE_SUDO}" cp -f -- "${pxe_tmp}" "${PXE_TFTP_DIR}/pxelinux.cfg/default"
        fi
      fi
    fi
    if (( deploy_pxe )); then
      rm -f -- "${pxe_tmp}"
      trap - RETURN
    fi
    echo "OK: TFTP assets deployed."
  fi

  if [[ "${target}" == "nfs" || "${target}" == "all" ]]; then
    validate_nfs_dir "${PXE_NFS_DIR}"
    local cpio_gz="${BR2_OUT}/images/rootfs.cpio.gz"
    [[ -f "${cpio_gz}" ]] || die "Missing ${cpio_gz}. Run './build.sh buildroot build' first."

    echo "WARNING: This will REPLACE all contents under NFS rootfs directory:"
    echo "  Source: ${cpio_gz} ($(stat -c%s "${cpio_gz}") bytes)"
    echo "  Target: ${PXE_SSH_HOST:+${PXE_SSH_HOST}:}${PXE_NFS_DIR}"
    confirm_yes "${assume_yes}"

    local extract_script
    extract_script="$(nfs_extract_script)"
    if [[ -n "${PXE_SSH_HOST}" ]]; then
      local q_dir
      q_dir="'${PXE_NFS_DIR}'"
      # Pass dynamic values via positional args so no variable is interpolated into extract_script.
      # Single-quoted script has no embedded single quotes, so it works under sh/dash/bash.
      ssh "${PXE_SSH_HOST}" "bash -c '${extract_script}' _ ${q_dir} '${PXE_USE_SUDO}'" < "${cpio_gz}"
    else
      bash -c "${extract_script}" _ "${PXE_NFS_DIR}" "${PXE_USE_SUDO}" < "${cpio_gz}"
    fi
    echo "OK: NFS rootfs deployed."
  fi
}

pxe_boot_cmds() {
  cat <<'EOF'
setenv autoload no
dhcp
pxe get
pxe boot
EOF
}

pxe_goto_uboot() {
  local dev="$1" baud="$2"
  serial_probe_prompt "${dev}" "${baud}"
  if [[ "${SERIAL_PROMPT}" == "login" ]]; then
    serial_login "${dev}" "${baud}"
    SERIAL_PROMPT="linux"
  fi
  case "${SERIAL_PROMPT}" in
    uboot)
      return 0
      ;;
    linux)
      echo "[pxe] Detected Linux shell; sending 'reboot' to enter U-Boot..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=reboot" --no-wait >/dev/null
      serial_wait_uboot "${dev}" "${baud}" 25
      return 0
      ;;
    *)
      die "Could not detect U-Boot or Linux prompt on ${dev}."
      ;;
  esac
}

cmd_pxe_boot() {
  local baud="${SERIAL_BAUD:-115200}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --baud) baud="${2:?missing value for --baud}"; shift 2 ;;
      *)      die "Unknown option '$1' for pxe boot (expected: --baud <rate>)" ;;
    esac
  done
  validate_baud "${baud}"

  local dev cmds line
  dev="$(resolve_serial_dev uart0)"
  cmds="$(pxe_boot_cmds)"

  pxe_goto_uboot "${dev}" "${baud}"

  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    if [[ "${line}" == "pxe boot" ]]; then
      echo "[pxe] Booting via ${line}..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=${line}" '--wait=login:' --timeout 45
      echo ""
      echo "[OK] PXE boot reached Linux login prompt."
      return 0
    fi
    if ! serial_capture exec --dev "${dev}" --baud "${baud}" "--cmd=${line}" '--wait==> ' --timeout 30; then
      printf '\003\n' | serial_cli exec --dev "${dev}" --baud "${baud}" --stdin '--wait==> ' --timeout 3 >/dev/null 2>&1 || true
      die "U-Boot command timed out: ${line}"
    fi
    if [[ "${line}" == dhcp* ]]; then
      if grep -qiE 'TFTP error|Retry count exceeded|File not found|Abort|No ethernet found' <<<"${SERIAL_CAPTURED}"; then
        die "U-Boot network command failed: ${line}"
      fi
    elif [[ "${line}" == "pxe get" ]]; then
      if ! grep -qE 'Config file .* found' <<<"${SERIAL_CAPTURED}"; then
        die "U-Boot PXE config not found (verify DHCP options 66/67/209 and './build.sh pxe deploy tftp')."
      fi
    fi
  done <<< "${cmds}"
}

cmd_pxe() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    deploy)         cmd_pxe_deploy "$@" ;;
    boot)           cmd_pxe_boot "$@" ;;
    help|-h|--help) usage_pxe ;;
    *)              usage_pxe >&2; die "Unknown pxe command '${sub}'" ;;
  esac
}
