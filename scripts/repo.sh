# shellcheck shell=bash

# Workspace status, checkpatch, and patch export helpers (sourced by build.sh).

cmd_repo_status() {
  local repos=(
    "${SCRIPT_DIR}"
    "${LINUX_DIR}"
    "${UBOOT_DIR}"
    "${BR2_EXT_DIR}"
    "${ARMBIAN_DIR}"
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
  check_linux
  check_uboot
}

replace_patches() {
  local src="$1" dst="$2"
  local stage
  mkdir -p -- "${dst}"
  stage="$(mktemp -d "${dst}/.sync-tmp.XXXXXX")"
  if [[ -n "$(find "${src}" -maxdepth 1 -type f -name '*.patch' -print -quit)" ]]; then
    cp -a -- "${src}"/*.patch "${stage}/"
  fi
  find "${dst}" -maxdepth 1 -type f -name '*.patch' -delete
  if [[ -n "$(find "${stage}" -maxdepth 1 -type f -name '*.patch' -print -quit)" ]]; then
    mv -f -- "${stage}"/*.patch "${dst}/"
  fi
  rmdir -- "${stage}"
}

cmd_repo_sync_patches() {
  local linux_ver="${LINUX_DIR##*/linux-}"
  [[ -n "${linux_ver}" && "${linux_ver}" != "${LINUX_DIR}" ]] || \
    die "Cannot derive Linux version from LINUX_DIR='${LINUX_DIR}'."
  local br2_linux_patches="${BR2_EXT_DIR}/board/alientek/atk-dlt153s-nand/patches/linux"
  local br2_uboot_patches="${BR2_EXT_DIR}/board/alientek/atk-dlt153s-nand/patches/uboot"
  local armbian_linux_patches="${ARMBIAN_DIR}/patch/kernel/archive/sun8i-t153-${linux_ver}"
  local armbian_uboot_patches="${ARMBIAN_DIR}/patch/u-boot/u-boot-sun8i-t153"

  local linux_base uboot_base tmp_dir
  linux_base="$(resolve_base_tag "${LINUX_DIR}" 1)"
  uboot_base="$(resolve_base_tag "${UBOOT_DIR}" 1)"

  tmp_dir="$(mktemp -d)"
  # Expand tmp_dir now so the trap still works after local scope exits.
  # shellcheck disable=SC2064
  trap "rm -rf -- '${tmp_dir}'" EXIT

  local tmp_br2_linux="${tmp_dir}/br2-linux"
  local tmp_armbian_linux="${tmp_dir}/armbian-linux"
  local tmp_br2_uboot="${tmp_dir}/br2-uboot"
  local tmp_armbian_uboot="${tmp_dir}/armbian-uboot"

  mkdir -p "${tmp_br2_linux}" "${tmp_armbian_linux}" "${tmp_br2_uboot}" "${tmp_armbian_uboot}"

  git -C "${LINUX_DIR}" format-patch -q -o "${tmp_br2_linux}" "${linux_base}..HEAD"
  git -C "${LINUX_DIR}" format-patch -q -o "${tmp_armbian_linux}" "${linux_base}..HEAD"
  git -C "${UBOOT_DIR}" format-patch -q -o "${tmp_br2_uboot}" "${uboot_base}..HEAD"
  git -C "${UBOOT_DIR}" format-patch -q -o "${tmp_armbian_uboot}" "${uboot_base}..HEAD"

  diff -ruN "${tmp_br2_linux}" "${tmp_armbian_linux}"
  diff -ruN "${tmp_br2_uboot}" "${tmp_armbian_uboot}"

  replace_patches "${tmp_br2_linux}" "${br2_linux_patches}"
  replace_patches "${tmp_armbian_linux}" "${armbian_linux_patches}"
  replace_patches "${tmp_br2_uboot}" "${br2_uboot_patches}"
  replace_patches "${tmp_armbian_uboot}" "${armbian_uboot_patches}"

  echo "OK: Linux patches synced ($(find "${br2_linux_patches}" -maxdepth 1 -name '*.patch' | wc -l) files, base=${linux_base})"
  echo "OK: U-Boot patches synced ($(find "${br2_uboot_patches}" -maxdepth 1 -name '*.patch' | wc -l) files, base=${uboot_base})"
}

cmd_repo() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    status)          cmd_repo_status "$@" ;;
    check)           cmd_repo_check "$@" ;;
    sync-patches)    cmd_repo_sync_patches "$@" ;;
    help|-h|--help)  usage_repo ;;
    *)               usage_repo >&2; die "Unknown repo action '${sub}'" ;;
  esac
}
