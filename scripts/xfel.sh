# shellcheck shell=bash

# xfel RAM boot and SPI-NAND flashing commands (sourced by build.sh).

fmt_file_size() {
  local file="$1"
  local size
  size="$(stat -c%s -- "${file}")"
  awk -v b="${size}" 'BEGIN {
    if (b >= 1048576) printf "%.2f MiB (%d B, 0x%x)", b/1048576, b, b
    else if (b >= 1024) printf "%.1f KiB (%d B, 0x%x)", b/1024, b, b
    else printf "%d B (0x%x)", b, b
  }'
}

xfel_ram_write() {
  local xfel="$1" addr="$2" file="$3" label="$4"
  echo "[RAM] ${label}: $(basename -- "${file}") [$(fmt_file_size "${file}")] -> DDR4 ${addr}"
  "${xfel}" write "${addr}" "${file}"
}

uboot_mtd_erase_part() {
  local dev="$1" baud="$2" part="$3" timeout="$4"
  echo "[MTD] Erase ${part}..."
  serial_capture exec --dev "${dev}" --baud "${baud}" \
    "--cmd=mtd erase ${part} && echo MTD_\"\"OK" '--wait=MTD_OK' --timeout "${timeout}" \
    || die "U-Boot mtd erase failed for ${part}."
  sleep 0.2
}

uboot_mtd_write_part() {
  local dev="$1" baud="$2" part="$3" ram_addr="$4" part_off="$5" file="$6" timeout="$7"
  local size aligned pad aligned_hex tail_hex pad_hex cmd
  size="$(stat -c%s -- "${file}")"
  aligned=$(( (size + 0x7ff) & ~0x7ff ))
  pad=$(( aligned - size ))
  aligned_hex="$(printf '0x%x' "${aligned}")"
  cmd="mtd write ${part} ${ram_addr} ${part_off} ${aligned_hex}"
  if (( pad > 0 )); then
    tail_hex="$(printf '0x%x' $((ram_addr + size)))"
    pad_hex="$(printf '0x%x' "${pad}")"
    cmd="mw.b ${tail_hex} 0xff ${pad_hex} && ${cmd}"
  fi
  echo "[MTD] Write ${part} @ ${part_off}: $(basename -- "${file}") [$(fmt_file_size "${file}"), aligned ${aligned_hex}]"
  serial_capture exec --dev "${dev}" --baud "${baud}" \
    "--cmd=${cmd} && echo MTD_\"\"OK" '--wait=MTD_OK' --timeout "${timeout}" \
    || die "U-Boot mtd write failed for ${part} @ ${part_off}."
  sleep 0.2
}

uboot_ubi_write_vol() {
  local dev="$1" baud="$2" vol="$3" ram_addr="$4" file="$5" timeout="$6"
  local size size_hex
  size="$(stat -c%s -- "${file}")"
  size_hex="$(printf '0x%x' "${size}")"
  echo "[UBI] Write volume '${vol}': $(basename -- "${file}") [$(fmt_file_size "${file}")]"
  serial_capture exec --dev "${dev}" --baud "${baud}" \
    "--cmd=ubi part ubi && ubi write ${ram_addr} ${vol} ${size_hex} && echo UBI_\"\"OK" \
    '--wait=UBI_OK' --timeout "${timeout}" \
    || die "U-Boot ubi write failed for volume '${vol}' (ensure mtd3 is initialized via 'xfel flash ubi')."
  sleep 0.2
}

xfel_ram_bootcmd() {
  local img="${BR2_OUT}/images"
  [[ -f "${img}/rootfs.cpio.gz" ]] || die "Missing ${img}/rootfs.cpio.gz. Run './build.sh buildroot build' first."
  local rfs_hex
  rfs_hex="$(printf '0x%x' "$(stat -c%s "${img}/rootfs.cpio.gz")")"
  cat <<EOF
setenv bootargs "console=ttyS0,115200"
bootz 0x46000000 0x49000000:${rfs_hex} 0x43000000
EOF
}

xfel_wait_device() {
  local xfel="$1" timeout="${2:-20}"
  local deadline=$((SECONDS + timeout)) out
  while (( SECONDS < deadline )); do
    if out="$("${xfel}" version 2>/dev/null)"; then
      echo "${out}"
      return 0
    fi
    sleep 0.25
  done
  return 1
}

cmd_xfel_enter() {
  local baud="${SERIAL_BAUD:-115200}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --baud) baud="${2:?missing value for --baud}"; shift 2 ;;
      *)      die "Unknown option '$1' for xfel enter (expected: --baud R)" ;;
    esac
  done
  validate_baud "${baud}"
  local xfel dev out
  xfel="$(detect_xfel)"
  if out="$("${xfel}" version 2>/dev/null)"; then
    echo "[OK] Already in FEL: ${out}"
    return 0
  fi

  dev="$(resolve_serial_dev uart0)"
  serial_probe_prompt "${dev}" "${baud}"
  if [[ "${SERIAL_PROMPT}" == "login" ]]; then
    serial_login "${dev}" "${baud}"
    SERIAL_PROMPT="linux"
  fi
  case "${SERIAL_PROMPT}" in
    uboot)
      echo "[xfel] Detected U-Boot prompt; sending 'fel'..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=fel" --no-wait >/dev/null
      ;;
    linux)
      echo "[xfel] Detected Linux shell; sending 'reboot fel'..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=reboot fel" --no-wait >/dev/null
      ;;
    *)
      echo "[xfel] Prompt not detected; waiting for FEL device..." >&2
      ;;
  esac

  if out="$(xfel_wait_device "${xfel}" 20)"; then
    echo "[OK] FEL detected: ${out}"
    return 0
  fi
  die "Timed out waiting for FEL device."
}

cmd_xfel_ram() {
  local baud="${SERIAL_BAUD:-115200}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --baud) baud="${2:?missing value for --baud}"; shift 2 ;;
      *)      die "Unknown option '$1' for xfel ram (expected: --baud <rate>)" ;;
    esac
  done
  validate_baud "${baud}"

  local xfel img dev boot_cmd
  xfel="$(detect_xfel)"
  dev="$(resolve_serial_dev uart0)"
  img="${BR2_OUT}/images"
  for f in u-boot.bin zImage sun8i-t153-atk-dlt153s.dtb rootfs.cpio.gz; do
    [[ -f "${img}/${f}" ]] || die "Missing ${img}/${f}. Run './build.sh buildroot build' first."
  done

  cmd_xfel_enter --baud "${baud}"

  echo "[RAM] Initializing DDR4 (atk-dlt153s)..."
  "${xfel}" ddr atk-dlt153s
  xfel_ram_write "${xfel}" 0x43500000 "${img}/u-boot.bin" "U-Boot"
  xfel_ram_write "${xfel}" 0x46000000 "${img}/zImage" "Kernel"
  xfel_ram_write "${xfel}" 0x43000000 "${img}/sun8i-t153-atk-dlt153s.dtb" "DTB"
  xfel_ram_write "${xfel}" 0x49000000 "${img}/rootfs.cpio.gz" "Rootfs"
  echo "[RAM] Executing U-Boot @ DDR4 0x43500000..."
  "${xfel}" exec 0x43500000

  # Addresses match PXE boot and avoid 0x42100000..0x42400000 (E907 reserved memory).
  boot_cmd="$(xfel_ram_bootcmd)"
  serial_wait_uboot "${dev}" "${baud}" 15
  serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=${boot_cmd}" '--wait=login:' --timeout 45
  echo ""
  echo "[OK] RAM boot reached Linux login prompt."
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
  local part="" assume_yes=0 baud="${SERIAL_BAUD:-115200}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) assume_yes=1; shift ;;
      --baud)   baud="${2:?missing value for --baud}"; shift 2 ;;
      -*)       die "Unknown option '$1' for xfel flash (expected: -y, --yes, --baud <rate>)" ;;
      *)
        [[ -z "${part}" ]] || die "Unexpected argument '$1' for xfel flash"
        part="$1"; shift
        ;;
    esac
  done
  validate_baud "${baud}"
  part="${part:-all}"
  local xfel dev img
  xfel="$(detect_xfel)"
  dev="$(resolve_serial_dev uart0)"
  img="${BR2_OUT}/images"

  case "${part}" in
    all|spl|uboot|env|ubi|boot|rootfs) ;;
    *) die "Unknown partition '${part}' (expected: all, spl, uboot, env, ubi, boot, or rootfs)" ;;
  esac

  [[ -f "${img}/u-boot.bin" ]] || die "Missing ${img}/u-boot.bin. Run './build.sh buildroot build' first."
  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    assert_image_size "${img}/sunxi-spl.bin" 0x20000
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    assert_image_size "${img}/u-boot-sunxi-with-spl.fit.fit" 0x180000
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    assert_image_size "${img}/rootfs.ubi" 0x1fe00000
  fi
  if [[ "${part}" == "boot" ]]; then
    assert_image_size "${img}/boot.itb" 0xa00000
  fi
  if [[ "${part}" == "rootfs" ]]; then
    assert_image_size "${img}/rootfs.ubifs" 0x2000000
  fi

  echo "WARNING: This will update SPI-NAND target '${part}' via RAM U-Boot (on-die ECC) from:"
  echo "  ${img}"
  echo "Planned SPI-NAND operations:"
  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    echo "  - spl (primary+backup): erase mtd0 (0x40000), write sunxi-spl.bin [$(fmt_file_size "${img}/sunxi-spl.bin")] @ 0x0 and @ 0x20000"
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    echo "  - uboot:  erase mtd1 (0x180000), write u-boot-sunxi-with-spl.fit.fit [$(fmt_file_size "${img}/u-boot-sunxi-with-spl.fit.fit")] @ 0x0"
  fi
  if [[ "${part}" == "all" || "${part}" == "env" ]]; then
    echo "  - env:    erase mtd2 (0x40000) [clear U-Boot environment]"
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    echo "  - ubi:    erase mtd3 (0x1fe00000), write rootfs.ubi [$(fmt_file_size "${img}/rootfs.ubi")] @ 0x0"
  fi
  if [[ "${part}" == "boot" ]]; then
    echo "  - boot:   ubi write volume 'boot' with boot.itb [$(fmt_file_size "${img}/boot.itb")] (preserves rootfs & data)"
  fi
  if [[ "${part}" == "rootfs" ]]; then
    echo "  - rootfs: ubi write volume 'rootfs' with rootfs.ubifs [$(fmt_file_size "${img}/rootfs.ubifs")] (preserves boot & data)"
  fi
  confirm_yes "${assume_yes}"

  # Flash via RAM U-Boot's mtd driver so both cold power-on FEL and warm
  # 'reboot fel' work identically: Linux/U-Boot disable GD5F4GM8UEYIG on-die
  # ECC (reg 0xB0 bit 4) at probe, and warm 'reboot fel' + xfel v1.4.0's 0xFF
  # soft reset leaves it off (all-0xFF ECC OOB -> -EBADMSG/-74 on mtd read).
  # RAM U-Boot mtd also skips factory bad blocks.
  cmd_xfel_enter --baud "${baud}"
  echo "[RAM] Initializing DDR4 (atk-dlt153s)..."
  "${xfel}" ddr atk-dlt153s
  xfel_ram_write "${xfel}" 0x43500000 "${img}/u-boot.bin" "U-Boot"
  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    xfel_ram_write "${xfel}" 0x46000000 "${img}/sunxi-spl.bin" "SPL"
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    xfel_ram_write "${xfel}" 0x46100000 "${img}/u-boot-sunxi-with-spl.fit.fit" "U-Boot FIT"
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    xfel_ram_write "${xfel}" 0x47000000 "${img}/rootfs.ubi" "UBI (boot+rootfs+data)"
  fi
  if [[ "${part}" == "boot" ]]; then
    xfel_ram_write "${xfel}" 0x47000000 "${img}/boot.itb" "UBI volume 'boot'"
  fi
  if [[ "${part}" == "rootfs" ]]; then
    xfel_ram_write "${xfel}" 0x47000000 "${img}/rootfs.ubifs" "UBI volume 'rootfs'"
  fi
  echo "[RAM] Executing U-Boot @ DDR4 0x43500000..."
  "${xfel}" exec 0x43500000
  serial_wait_uboot "${dev}" "${baud}" 15

  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    uboot_mtd_erase_part "${dev}" "${baud}" spl 30
    uboot_mtd_write_part "${dev}" "${baud}" spl 0x46000000 0x0 "${img}/sunxi-spl.bin" 30
    uboot_mtd_write_part "${dev}" "${baud}" spl 0x46000000 0x20000 "${img}/sunxi-spl.bin" 30
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    uboot_mtd_erase_part "${dev}" "${baud}" uboot 30
    uboot_mtd_write_part "${dev}" "${baud}" uboot 0x46100000 0x0 "${img}/u-boot-sunxi-with-spl.fit.fit" 30
  fi
  if [[ "${part}" == "all" || "${part}" == "env" ]]; then
    uboot_mtd_erase_part "${dev}" "${baud}" env 30
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    uboot_mtd_erase_part "${dev}" "${baud}" ubi 120
    uboot_mtd_write_part "${dev}" "${baud}" ubi 0x47000000 0x0 "${img}/rootfs.ubi" 180
  fi
  if [[ "${part}" == "boot" ]]; then
    uboot_ubi_write_vol "${dev}" "${baud}" boot 0x47000000 "${img}/boot.itb" 60
  fi
  if [[ "${part}" == "rootfs" ]]; then
    uboot_ubi_write_vol "${dev}" "${baud}" rootfs 0x47000000 "${img}/rootfs.ubifs" 120
  fi

  if [[ "${part}" == "all" ]]; then
    echo "[SPI-NAND] Resetting board..."
    serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=reset" --no-wait >/dev/null
    echo "OK: SPI-NAND flashed (all) via U-Boot MTD and reset."
  elif [[ "${part}" == "boot" || "${part}" == "rootfs" ]]; then
    echo "OK: UBI volume '${part}' updated via U-Boot UBI (board is at U-Boot prompt)."
  else
    echo "OK: SPI-NAND partition '${part}' flashed via U-Boot MTD (board is at U-Boot prompt)."
  fi
}

cmd_xfel() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    enter)          cmd_xfel_enter "$@" ;;
    ram)            cmd_xfel_ram "$@" ;;
    flash)          cmd_xfel_flash "$@" ;;
    help|-h|--help) usage_xfel ;;
    *)              usage_xfel >&2; die "Unknown xfel command '${sub}'" ;;
  esac
}
