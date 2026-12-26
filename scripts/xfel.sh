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

xfel_nand_erase() {
  local xfel="$1" part="$2" offset="$3" size="$4"
  local end_hex
  end_hex="$(printf '0x%x' $((offset + size)))"
  echo "[SPI-NAND] Erase ${part}: ${offset}..${end_hex} (size ${size})"
  "${xfel}" spinand erase "${offset}" "${size}"
}

xfel_nand_write() {
  local xfel="$1" part="$2" offset="$3" file="$4"
  echo "[SPI-NAND] Write ${part} @ ${offset}: $(basename -- "${file}") [$(fmt_file_size "${file}")]"
  "${xfel}" spinand write "${offset}" "${file}"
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
  local baud="${1:-115200}"
  validate_baud "${baud}"
  local xfel dev probe out
  xfel="$(detect_xfel)"
  if out="$("${xfel}" version 2>/dev/null)"; then
    echo "[OK] Already in FEL: ${out}"
    return 0
  fi

  dev="$(resolve_serial_dev uart0)"
  probe="$(serial_cli exec --dev "${dev}" --baud "${baud}" --cmd "" \
    --wait '=> ' --wait '# ' --wait '$ ' --wait 'login:' \
    --wait 'Hit any key to stop autoboot' --timeout 4 || true)"

  if [[ "${probe}" == *"Hit any key to stop autoboot"* ]]; then
    serial_cli exec --dev "${dev}" --baud "${baud}" --cmd " " --wait '=> ' --timeout 5 >/dev/null
    probe="=> "
  fi

  case "${probe}" in
    *"=> "*)
      echo "[xfel] Detected U-Boot prompt; sending 'fel'..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" --cmd "fel" --no-wait >/dev/null
      ;;
    *"# "*|*"$ "*)
      echo "[xfel] Detected Linux shell; sending 'reboot fel'..." >&2
      serial_cli exec --dev "${dev}" --baud "${baud}" --cmd "reboot fel" --no-wait >/dev/null
      ;;
    *"login:"*)
      die "Board is at login prompt; log in first, then retry."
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
  local do_boot=0 baud="115200"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --boot) do_boot=1; shift ;;
      --baud) baud="${2:?missing value for --baud}"; shift 2 ;;
      *)      die "Unknown option '$1' for xfel ram (expected: --boot, --baud <rate>)" ;;
    esac
  done
  validate_baud "${baud}"

  local xfel img dev boot_cmd hit
  xfel="$(detect_xfel)"
  img="${BR2_OUT}/images"
  for f in u-boot.bin zImage sun8i-t153-atk-dlt153s-nand.dtb rootfs.cpio.gz; do
    [[ -f "${img}/${f}" ]] || die "Missing ${img}/${f}. Run './build.sh buildroot build' first."
  done

  if (( do_boot )); then
    dev="$(resolve_serial_dev uart0)"
    cmd_xfel_enter "${baud}"
  fi

  echo "[RAM] Initializing DDR4 (atk-dlt153s)..."
  "${xfel}" ddr atk-dlt153s
  xfel_ram_write "${xfel}" 0x43500000 "${img}/u-boot.bin" "U-Boot"
  xfel_ram_write "${xfel}" 0x46000000 "${img}/zImage" "Kernel"
  xfel_ram_write "${xfel}" 0x43000000 "${img}/sun8i-t153-atk-dlt153s-nand.dtb" "DTB"
  xfel_ram_write "${xfel}" 0x49000000 "${img}/rootfs.cpio.gz" "Rootfs"
  echo "[RAM] Executing U-Boot @ DDR4 0x43500000..."
  "${xfel}" exec 0x43500000

  boot_cmd="$(xfel_ram_bootcmd)"
  if (( ! do_boot )); then
    # Addresses match net-boot and avoid 0x42100000..0x42400000 (E907 reserved memory).
    echo "Loaded into DDR4 (no flash touched). At the U-Boot prompt run:"
    printf '%s\n' "${boot_cmd}" | sed 's/^/  /'
    return 0
  fi

  local hit_file wait_rc=0
  hit_file="$(mktemp)"
  serial_cli wait --dev "${dev}" --baud "${baud}" \
    '--pattern==> ' '--pattern=Hit any key to stop autoboot' --timeout 15 \
    > "${hit_file}" || wait_rc=$?
  cat "${hit_file}"
  hit="$(<"${hit_file}")"
  rm -f "${hit_file}"
  if (( wait_rc != 0 )); then
    return "${wait_rc}"
  fi
  if [[ "${hit}" == *"Hit any key to stop autoboot"* ]]; then
    serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd= " '--wait==> ' --timeout 5
  fi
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
  echo "Planned SPI-NAND operations:"
  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    echo "  - spl (primary+backup): erase 0x0..0x40000 (0x40000), write sunxi-spl.bin [$(fmt_file_size "${img}/sunxi-spl.bin")] @ 0x0 and @ 0x20000"
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    echo "  - uboot:  erase 0x40000..0x1c0000 (0x180000), write u-boot-sunxi-with-spl.fit.fit [$(fmt_file_size "${img}/u-boot-sunxi-with-spl.fit.fit")] @ 0x40000"
  fi
  if [[ "${part}" == "all" || "${part}" == "env" ]]; then
    echo "  - env:    erase 0x1c0000..0x200000 (0x40000) [clear U-Boot environment]"
  fi
  if [[ "${part}" == "all" || "${part}" == "kernel" ]]; then
    echo "  - kernel: erase 0x200000..0xc00000 (0xa00000), write kernel.itb [$(fmt_file_size "${img}/kernel.itb")] @ 0x200000"
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    echo "  - ubi:    erase 0xc00000..0x20000000 (0x1f400000), write rootfs.ubi [$(fmt_file_size "${img}/rootfs.ubi")] @ 0xc00000"
  fi
  read -r -p "Type YES to continue: " confirm
  [[ "${confirm}" == "YES" ]] || die "Aborted."

  if [[ "${part}" == "all" || "${part}" == "spl" ]]; then
    xfel_nand_erase "${xfel}" "spl" 0x0 0x40000 && \
      xfel_nand_write "${xfel}" "spl (primary)" 0x0 "${img}/sunxi-spl.bin" && \
      xfel_nand_write "${xfel}" "spl (backup)" 0x20000 "${img}/sunxi-spl.bin"
  fi
  if [[ "${part}" == "all" || "${part}" == "uboot" ]]; then
    xfel_nand_erase "${xfel}" "uboot" 0x40000 0x180000 && \
      xfel_nand_write "${xfel}" "uboot" 0x40000 "${img}/u-boot-sunxi-with-spl.fit.fit"
  fi
  if [[ "${part}" == "all" || "${part}" == "env" ]]; then
    xfel_nand_erase "${xfel}" "env" 0x1c0000 0x40000
  fi
  if [[ "${part}" == "all" || "${part}" == "kernel" ]]; then
    xfel_nand_erase "${xfel}" "kernel" 0x200000 0xa00000 && \
      xfel_nand_write "${xfel}" "kernel" 0x200000 "${img}/kernel.itb"
  fi
  if [[ "${part}" == "all" || "${part}" == "ubi" ]]; then
    xfel_nand_erase "${xfel}" "ubi" 0xc00000 0x1f400000 && \
      xfel_nand_write "${xfel}" "ubi" 0xc00000 "${img}/rootfs.ubi"
  fi

  if [[ "${part}" == "all" ]]; then
    echo "[SPI-NAND] Resetting board..."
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
    enter)          cmd_xfel_enter "$@" ;;
    ram)            cmd_xfel_ram "$@" ;;
    flash)          cmd_xfel_flash "$@" ;;
    help|-h|--help) usage_xfel ;;
    *)              usage_xfel >&2; die "Unknown xfel command '${sub}'" ;;
  esac
}
