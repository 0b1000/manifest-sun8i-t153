# shellcheck shell=bash

# Workspace status, checkpatch, and patch export helpers (sourced by build.sh).

cmd_repo_status() {
  local repos=(
    "${SCRIPT_DIR}"
    "${LINUX_DIR}"
    "${UBOOT_DIR}"
    "${BR2_EXT_DIR}"
    "${ARMBIAN_EXT_DIR}"
    "${ZEPHYR_DIR}"
  )
  for r in "${repos[@]}"; do
    [[ -e "${r}/.git" ]] || continue
    echo "=== $(basename "${r}") ==="
    git -C "${r}" status -sb
  done
}

check_linux() {
  local linux_base
  linux_base="$(resolve_base_tag "${LINUX_DIR}")"
  echo "=== Linux checkpatch (--strict, base=${linux_base}) ==="
  (cd "${LINUX_DIR}" && ./scripts/checkpatch.pl --strict -g "${linux_base}..HEAD")
}

check_uboot() {
  local uboot_base
  uboot_base="$(resolve_base_tag "${UBOOT_DIR}")"
  echo "=== U-Boot checkpatch (base=${uboot_base}) ==="
  (cd "${UBOOT_DIR}" && ./scripts/checkpatch.pl -g "${uboot_base}..HEAD")
}

cmd_repo_check() {
  local rc=0
  check_linux || rc=1
  check_uboot || rc=1
  return "${rc}"
}

replace_patches() {
  local src="$1" dst="$2"
  mkdir -p -- "${dst}"
  find "${dst}" -maxdepth 1 -type f -name '*.patch' -delete
  if [[ -n "$(find "${src}" -maxdepth 1 -type f -name '*.patch' -print -quit)" ]]; then
    cp -a -- "${src}"/*.patch "${dst}/"
  fi
}

cmd_repo_export() {
  local lv_major lv_patch linux_ver
  lv_major="$(awk -F'= *' '$1 ~ /^VERSION *$/ { print $2; exit }' "${LINUX_DIR}/Makefile")"
  lv_patch="$(awk -F'= *' '$1 ~ /^PATCHLEVEL *$/ { print $2; exit }' "${LINUX_DIR}/Makefile")"
  linux_ver="${lv_major}.${lv_patch}"
  [[ "${lv_major}" =~ ^[0-9]+$ && "${lv_patch}" =~ ^[0-9]+$ ]] || \
    die "Cannot derive Linux version from ${LINUX_DIR}/Makefile."
  local br2_linux_patches="${BR2_EXT_DIR}/board/alientek/atk-dlt153s/patches/linux"
  local br2_uboot_patches="${BR2_EXT_DIR}/board/alientek/atk-dlt153s/patches/uboot"
  local armbian_linux_patches="${ARMBIAN_EXT_DIR}/kernel/archive/sun8i-t153-${linux_ver}"
  local armbian_uboot_patches="${ARMBIAN_EXT_DIR}/u-boot/u-boot-sun8i-t153"

  local linux_base uboot_base tmp_dir
  linux_base="$(resolve_base_tag "${LINUX_DIR}" 1)"
  uboot_base="$(resolve_base_tag "${UBOOT_DIR}" 1)"

  tmp_dir="$(mktemp -d)"
  # Expand tmp_dir now so the trap still works after local scope exits.
  # shellcheck disable=SC2064
  trap "rm -rf -- '${tmp_dir}'" EXIT

  local tmp_linux="${tmp_dir}/linux"
  local tmp_uboot="${tmp_dir}/uboot"

  mkdir -p "${tmp_linux}" "${tmp_uboot}"

  git -C "${LINUX_DIR}" format-patch -q -o "${tmp_linux}" "${linux_base}..HEAD"
  git -C "${UBOOT_DIR}" format-patch -q -o "${tmp_uboot}" "${uboot_base}..HEAD"

  replace_patches "${tmp_linux}" "${br2_linux_patches}"
  replace_patches "${tmp_linux}" "${armbian_linux_patches}"
  replace_patches "${tmp_uboot}" "${br2_uboot_patches}"
  replace_patches "${tmp_uboot}" "${armbian_uboot_patches}"

  echo "OK: Linux patches synced ($(find "${br2_linux_patches}" -maxdepth 1 -name '*.patch' | wc -l) files, base=${linux_base})"
  echo "OK: U-Boot patches synced ($(find "${br2_uboot_patches}" -maxdepth 1 -name '*.patch' | wc -l) files, base=${uboot_base})"
}

cmd_repo() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    status)          cmd_repo_status "$@" ;;
    check)           cmd_repo_check "$@" ;;
    export)          cmd_repo_export "$@" ;;
    help|-h|--help)  usage_repo ;;
    *)               usage_repo >&2; die "Unknown repo action '${sub}'" ;;
  esac
}
