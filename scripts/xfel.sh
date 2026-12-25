# shellcheck shell=bash

# xfel RAM boot and SPI-NAND flashing commands (sourced by build.sh).

cmd_xfel_ram() {
  local xfel img
  xfel="$(detect_xfel)"
  img="${BR2_OUT}/images"
  for f in u-boot.bin zImage sun8i-t153-atk-dlt153s-nand.dtb rootfs.cpio.gz; do
    [[ -f "${img}/${f}" ]] || die "Missing ${img}/${f}. Run './build.sh buildroot build' first."
  done
  local rfs_hex
  rfs_hex="$(printf '0x%x' "$(stat -c%s "${img}/rootfs.cpio.gz")")"

  "${xfel}" ddr atk-dlt153s
  "${xfel}" write 0x43500000 "${img}/u-boot.bin"
  "${xfel}" write 0x46000000 "${img}/zImage"
  "${xfel}" write 0x43000000 "${img}/sun8i-t153-atk-dlt153s-nand.dtb"
  "${xfel}" write 0x49000000 "${img}/rootfs.cpio.gz"
  "${xfel}" exec 0x43500000

  cat <<EOF
Loaded into DDR4 (no flash touched). Addresses match net-boot
(kernel_addr_r=0x46000000, fdt_addr_r=0x43000000, rootfs=0x49000000;
avoids 0x42100000..0x42400000 E907 reserved memory and 0x43500000 u-boot.bin).
At the U-Boot prompt run:
  setenv initrd_high 0xffffffff
  setenv fdt_high 0xffffffff
  setenv bootargs "console=ttyS0,115200"
  bootz 0x46000000 0x49000000:${rfs_hex} 0x43000000
EOF
}

assert_image_size() {
  local file="$1" max_hex="$2"
  local size max_bytes
  [[ -f "${file}" ]] || die "Missing ${file}."
  size="$(stat -c%s -- "${file}")"
  max_bytes=$((max_hex))
  (( size <= max_bytes )) || \
    die "Image ${file} (${size} bytes) exceeds partition limit ${max_hex} (${max_bytes} bytes)."
}

cmd_xfel_flash() {
  local part="${1:-all}"
  local xfel img
  xfel="$(detect_xfel)"
  img="${BR2_OUT}/images"

  case "${part}" in
    all|spl|uboot|env|kernel|ubi) ;;
    *) die "Unknown partition '${part}' (expected: all, spl, uboot, env, kernel, or ubi)" ;;
  esac

  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    assert_image_size "${img}/sunxi-spl.bin" 0x20000
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    assert_image_size "${img}/u-boot-sunxi-with-spl.fit.fit" 0x180000
  fi
  if [[ "${part}" == "all" || "${part}" == "kernel" ]]; then
    assert_image_size "${img}/kernel.itb" 0xa00000
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    assert_image_size "${img}/rootfs.ubi" 0x1f400000
  fi

  echo "WARNING: This will ERASE and REFLASH SPI-NAND partition '${part}' from:"
  echo "  ${img}"
  read -r -p "Type YES to continue: " confirm
  [[ "${confirm}" == "YES" ]] || die "Aborted."

  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    "${xfel}" spinand erase 0x0 0x40000 && \
      "${xfel}" spinand write 0x0 "${img}/sunxi-spl.bin" && \
      "${xfel}" spinand write 0x20000 "${img}/sunxi-spl.bin"
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    "${xfel}" spinand erase 0x40000 0x180000 && \
      "${xfel}" spinand write 0x40000 "${img}/u-boot-sunxi-with-spl.fit.fit"
  fi
  if [[ "${part}" == "all" || "${part}" == "env" ]]; then
    "${xfel}" spinand erase 0x1c0000 0x40000
  fi
  if [[ "${part}" == "all" || "${part}" == "kernel" ]]; then
    "${xfel}" spinand erase 0x200000 0xa00000 && \
      "${xfel}" spinand write 0x200000 "${img}/kernel.itb"
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    "${xfel}" spinand erase 0xc00000 0x1f400000 && \
      "${xfel}" spinand write 0xc00000 "${img}/rootfs.ubi"
  fi

  if [[ "${part}" == "all" ]]; then
    "${xfel}" reset
    echo "OK: SPI-NAND flashed (all) and reset."
  else
    echo "OK: SPI-NAND partition '${part}' flashed. Run '${xfel} reset' when ready."
  fi
}

cmd_xfel() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    ram)            cmd_xfel_ram "$@" ;;
    flash)          cmd_xfel_flash "$@" ;;
    help|-h|--help) usage_xfel ;;
    *)              usage_xfel >&2; die "Unknown xfel command '${sub}'" ;;
  esac
}
