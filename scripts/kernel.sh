# shellcheck shell=bash

# Linux kernel (linux-7.3) actions (sourced by build.sh).

kernel_build() {
  build_kconfig_project "${LINUX_DIR}" "${LINUX_OUT}" \
    sunxi_defconfig \
    "${BR2_EXT_DIR}/board/alientek/atk-dlt153s-nand/linux.fragment" \
    zImage dtbs modules
  echo "OK: ${LINUX_OUT}/arch/arm/boot/zImage"
}

kernel_make() {
  run_kconfig_make "${LINUX_DIR}" "${LINUX_OUT}" "$@"
}

kernel_clean() {
  assert_safe_rm_target "${LINUX_OUT}"
  rm -rf -- "${LINUX_OUT}"
  echo "Cleaned: kernel (${LINUX_OUT})"
}

cmd_kernel() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    build)           kernel_build "$@" ;;
    make)            kernel_make "$@" ;;
    check)           check_linux ;;
    clean)           kernel_clean ;;
    help|-h|--help)  usage_kernel ;;
    *)               usage_kernel >&2; die "Unknown kernel action '${sub}'" ;;
  esac
}
