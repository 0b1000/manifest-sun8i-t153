# shellcheck shell=bash

# U-Boot (u-boot-2026.10) actions (sourced by build.sh).

uboot_build() {
  build_kconfig_project "${UBOOT_DIR}" "${UBOOT_OUT}" \
    sun8i-t153-atk-dlt153s-nand_defconfig \
    "${BR2_EXT_DIR}/board/alientek/atk-dlt153s-nand/uboot.fragment"
  echo "OK: ${UBOOT_OUT}/u-boot-sunxi-with-spl.fit.fit"
}

uboot_make() {
  run_kconfig_make "${UBOOT_DIR}" "${UBOOT_OUT}" "$@"
}

uboot_clean() {
  assert_safe_rm_target "${UBOOT_OUT}"
  rm -rf -- "${UBOOT_OUT}"
  echo "Cleaned: uboot (${UBOOT_OUT})"
}

cmd_uboot() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    build)           uboot_build "$@" ;;
    make)            uboot_make "$@" ;;
    check)           check_uboot ;;
    clean)           uboot_clean ;;
    help|-h|--help)  usage_uboot ;;
    *)               usage_uboot >&2; die "Unknown uboot action '${sub}'" ;;
  esac
}
