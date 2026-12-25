# shellcheck shell=bash

# TFTP/NFS deployment and U-Boot net-boot helpers (sourced by build.sh).

resolve_net_kernel() {
  local dtb_name="sun8i-t153-atk-dlt153s-nand.dtb"
  local linux_z="${LINUX_OUT}/arch/arm/boot/zImage"
  local linux_d="${LINUX_OUT}/arch/arm/boot/dts/allwinner/${dtb_name}"
  local br2_z="${BR2_OUT}/images/zImage"
  local br2_d="${BR2_OUT}/images/${dtb_name}"

  case "${NET_KERNEL_SRC}" in
    linux)
      [[ -f "${linux_z}" && -f "${linux_d}" ]] || die "Missing ${linux_z} or ${linux_d}. Run './build.sh kernel build' first."
      NET_ZIMAGE="${linux_z}"
      NET_DTB="${linux_d}"
      ;;
    buildroot)
      [[ -f "${br2_z}" && -f "${br2_d}" ]] || die "Missing ${br2_z} or ${br2_d}. Run './build.sh buildroot build' first."
      NET_ZIMAGE="${br2_z}"
      NET_DTB="${br2_d}"
      ;;
    auto)
      if [[ -f "${linux_z}" && -f "${linux_d}" ]]; then
        NET_ZIMAGE="${linux_z}"
        NET_DTB="${linux_d}"
      elif [[ -f "${br2_z}" && -f "${br2_d}" ]]; then
        NET_ZIMAGE="${br2_z}"
        NET_DTB="${br2_d}"
      else
        die "No zImage/DTB found in ${LINUX_OUT} or ${BR2_OUT}/images. Run './build.sh kernel build' or './build.sh buildroot build'."
      fi
      ;;
    *)
      die "Unknown NET_KERNEL_SRC '${NET_KERNEL_SRC}' (expected: auto, linux, or buildroot)"
      ;;
  esac
}

validate_tftp_dir() {
  local dir="$1"
  [[ -n "${dir}" ]] || die "NET_TFTP_DIR is required. See manifest/.env.local.example."
  [[ "${dir}" == /* ]] || die "NET_TFTP_DIR must be an absolute path: ${dir}"
  case "${dir}" in
    *..*|*$'\n'*|*$'\r'*|*"'"*)
      die "Refusing unsafe NET_TFTP_DIR '${dir}' (must not contain '..', newlines, or single quotes)."
      ;;
  esac
}

validate_nfs_dir() {
  local dir="$1"
  [[ -n "${dir}" ]] || die "NET_NFS_DIR is required. See manifest/.env.local.example."
  [[ "${dir}" == /* ]] || die "NET_NFS_DIR must be an absolute path: ${dir}"
  case "${dir}" in
    /|/bin|/boot|/dev|/etc|/home|/lib|/opt|/proc|/root|/run|/sbin|/srv|/srv/rootfs|/srv/tftp|/sys|/tmp|/usr|/var|*/)
      die "Refusing unsafe NET_NFS_DIR '${dir}' (use a dedicated leaf directory without trailing slash)."
      ;;
    *..*|*[[:space:]]*|*"'"*)
      die "Refusing unsafe NET_NFS_DIR '${dir}' (must not contain '..', whitespace, or single quotes)."
      ;;
  esac
  local slashes="${dir//[^\/]/}"
  (( ${#slashes} >= 3 )) || \
    die "Refusing unsafe NET_NFS_DIR '${dir}' (must have at least 3 '/' levels, e.g. /srv/nfs/t153)."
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

deploy_nfs_from_stdin() {
  local dir="$1" use_sudo="$2"
  local tmp="${dir}.tmp.$$"
  local old="${dir}.old.$$"
  cleanup_nfs_tmp() {
    run_priv_cmd "${use_sudo}" rm -rf -- "${tmp}" >/dev/null 2>&1 || true
  }
  trap cleanup_nfs_tmp EXIT
  run_priv_cmd "${use_sudo}" mkdir -p -- "$(dirname -- "${dir}")"
  run_priv_cmd "${use_sudo}" rm -rf -- "${tmp}"
  run_priv_cmd "${use_sudo}" mkdir -m 0755 -- "${tmp}"
  gzip -dc | run_priv_cmd "${use_sudo}" cpio -D "${tmp}" -idmu --quiet
  if [[ -z "$(run_priv_cmd "${use_sudo}" find "${tmp}" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    echo "ERROR: extracted rootfs in ${tmp} is empty" >&2
    exit 1
  fi
  if run_priv_cmd "${use_sudo}" test -e "${dir}"; then
    run_priv_cmd "${use_sudo}" mv -- "${dir}" "${old}"
    if ! run_priv_cmd "${use_sudo}" mv -- "${tmp}" "${dir}"; then
      run_priv_cmd "${use_sudo}" mv -- "${old}" "${dir}" || true
      exit 1
    fi
    run_priv_cmd "${use_sudo}" rm -rf -- "${old}"
  else
    run_priv_cmd "${use_sudo}" mv -- "${tmp}" "${dir}"
  fi
  trap - EXIT
}

cmd_net_deploy() {
  local target="${1:-all}"
  case "${target}" in
    all|tftp|nfs) ;;
    *) die "Unknown net deploy target '${target}' (expected: all, tftp, or nfs)" ;;
  esac
  case "${NET_USE_SUDO}" in
    0|1) ;;
    *) die "Invalid NET_USE_SUDO '${NET_USE_SUDO}' (expected: 0 or 1)" ;;
  esac

  if [[ "${target}" == "tftp" || "${target}" == "all" ]]; then
    validate_tftp_dir "${NET_TFTP_DIR}"
    resolve_net_kernel
    echo "Deploying TFTP kernel/DTB:"
    echo "  zImage: ${NET_ZIMAGE} ($(stat -c%s "${NET_ZIMAGE}") bytes)"
    echo "  DTB:    ${NET_DTB} ($(stat -c%s "${NET_DTB}") bytes)"
    echo "  Target: ${NET_SSH_HOST:+${NET_SSH_HOST}:}${NET_TFTP_DIR}/"

    if [[ -n "${NET_SSH_HOST}" ]]; then
      local q_dir
      q_dir="'${NET_TFTP_DIR}'"
      ssh "${NET_SSH_HOST}" "bash -s -- ${q_dir} '${NET_USE_SUDO}'" <<'EOF'
set -euo pipefail
dir="$1"
use_sudo="$2"
if ! mkdir -p -- "${dir}" 2>/dev/null; then
  if [[ "${use_sudo}" == "1" ]]; then
    sudo -n mkdir -p -- "${dir}"
  else
    mkdir -p -- "${dir}"
  fi
fi
EOF
      scp "${NET_ZIMAGE}" "${NET_DTB}" "${NET_SSH_HOST}:${NET_TFTP_DIR}/"
    else
      if ! mkdir -p -- "${NET_TFTP_DIR}" 2>/dev/null; then
        run_priv_cmd "${NET_USE_SUDO}" mkdir -p -- "${NET_TFTP_DIR}"
      fi
      if ! cp -f -- "${NET_ZIMAGE}" "${NET_DTB}" "${NET_TFTP_DIR}/" 2>/dev/null; then
        run_priv_cmd "${NET_USE_SUDO}" cp -f -- "${NET_ZIMAGE}" "${NET_DTB}" "${NET_TFTP_DIR}/"
      fi
    fi
    echo "OK: TFTP assets deployed."
  fi

  if [[ "${target}" == "nfs" || "${target}" == "all" ]]; then
    validate_nfs_dir "${NET_NFS_DIR}"
    local cpio_gz="${BR2_OUT}/images/rootfs.cpio.gz"
    [[ -f "${cpio_gz}" ]] || die "Missing ${cpio_gz}. Run './build.sh buildroot build' first."
    gzip -t "${cpio_gz}" || die "Corrupt archive: ${cpio_gz}"

    echo "WARNING: This will REPLACE all contents under NFS rootfs directory:"
    echo "  Source: ${cpio_gz} ($(stat -c%s "${cpio_gz}") bytes)"
    echo "  Target: ${NET_SSH_HOST:+${NET_SSH_HOST}:}${NET_NFS_DIR}"
    if [[ "${NET_FORCE}" != "1" ]]; then
      local confirm
      read -r -p "Type YES to continue: " confirm
      [[ "${confirm}" == "YES" ]] || die "Aborted."
    fi

    if [[ -n "${NET_SSH_HOST}" ]]; then
      local q_dir remote_script
      q_dir="'${NET_NFS_DIR}'"
      # Pass dynamic values via positional args so no variable is interpolated into remote_script.
      # Single-quoted script has no embedded single quotes, so it works under sh/dash/bash.
      remote_script='set -euo pipefail; dir="$1"; use_sudo="$2"; run_priv() { if [[ "${use_sudo}" == "1" ]]; then sudo -n "$@"; else "$@"; fi; }; tmp="${dir}.tmp.$$"; old="${dir}.old.$$"; cleanup() { run_priv rm -rf -- "${tmp}" >/dev/null 2>&1 || true; }; trap cleanup EXIT; run_priv mkdir -p -- "$(dirname -- "${dir}")"; run_priv rm -rf -- "${tmp}"; run_priv mkdir -m 0755 -- "${tmp}"; gzip -dc | run_priv cpio -D "${tmp}" -idmu --quiet; test -n "$(run_priv find "${tmp}" -mindepth 1 -maxdepth 1 -print -quit)"; if run_priv test -e "${dir}"; then run_priv mv -- "${dir}" "${old}"; if ! run_priv mv -- "${tmp}" "${dir}"; then run_priv mv -- "${old}" "${dir}" || true; exit 1; fi; run_priv rm -rf -- "${old}"; else run_priv mv -- "${tmp}" "${dir}"; fi; trap - EXIT'
      ssh "${NET_SSH_HOST}" "bash -c '${remote_script}' _ ${q_dir} '${NET_USE_SUDO}'" < "${cpio_gz}"
    else
      (deploy_nfs_from_stdin "${NET_NFS_DIR}" "${NET_USE_SUDO}") < "${cpio_gz}"
    fi
    echo "OK: NFS rootfs deployed."
  fi
}

cmd_net_boot() {
  local server_ip="${NET_SERVER_IP:-<SERVER_IP>}"
  local nfs_dir="${NET_NFS_DIR:-<NFS_DIR>}"
  local prefix="${NET_TFTP_PREFIX}"
  while [[ "${prefix}" == */ ]]; do
    prefix="${prefix%/}"
  done
  prefix="${prefix:+${prefix}/}"
  cat <<EOF
At the U-Boot prompt (uses kernel_addr_r=0x46000000, fdt_addr_r=0x43000000):
  setenv autoload no
  dhcp
  setenv serverip ${server_ip}
  tftp \${kernel_addr_r} ${prefix}zImage
  tftp \${fdt_addr_r} ${prefix}sun8i-t153-atk-dlt153s-nand.dtb
  setenv bootargs "console=ttyS0,115200 root=/dev/nfs rw nfsroot=${server_ip}:${nfs_dir},nfsvers=3,tcp ip=dhcp"
  bootz \${kernel_addr_r} - \${fdt_addr_r}
EOF
}

cmd_net() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    deploy)         cmd_net_deploy "$@" ;;
    boot)           cmd_net_boot "$@" ;;
    help|-h|--help) usage_net ;;
    *)              usage_net >&2; die "Unknown net command '${sub}'" ;;
  esac
}
