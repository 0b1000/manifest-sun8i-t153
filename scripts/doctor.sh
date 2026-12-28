# shellcheck shell=bash

# Read-only environment readiness check (sourced by build.sh).
# Shows non-secret config values for debugging; never echoes SERIAL_LOGIN_PASS.

doctor_check_serial() {
  local name="$1" val="$2"
  if [[ -z "${val}" ]]; then
    printf '  [MISSING] %-24s not set (configure in manifest/.env.local)\n' "${name}"
    return 1
  elif [[ ! -e "${val}" ]]; then
    printf '  [MISSING] %-24s not found: %s\n' "${name}" "${val}"
    return 1
  elif [[ ! -r "${val}" || ! -w "${val}" ]]; then
    printf '  [WARN]    %-24s no rw access (check dialout group): %s\n' "${name}" "${val}"
    return 1
  else
    printf '  [OK]      %-24s %s (rw)\n' "${name}" "${val}"
    return 0
  fi
}

doctor_check_env_value() {
  local name="$1" val="$2"
  if [[ -n "${val}" ]]; then
    printf '  [OK]      %-24s %s\n' "${name}" "${val}"
    return 0
  else
    printf '  [INFO]    %-24s not set\n' "${name}"
    return 1
  fi
}

cmd_doctor() {
  local ok=0 warn=0 cross="" xfel=""
  local env_file="${SCRIPT_DIR}/.env.local"

  echo "=== Local Config ==="
  if [[ -f "${env_file}" ]]; then
    local mode tracked="no"
    mode="$(stat -c '%a' "${env_file}")"
    if git -C "${SCRIPT_DIR}" ls-files --error-unmatch .env.local >/dev/null 2>&1; then
      tracked="yes"
    fi
    if [[ "${tracked}" == "yes" ]]; then
      echo "  [WARN]    manifest/.env.local exists (mode ${mode}), TRACKED BY GIT!"
      warn=$((warn + 1))
    else
      echo "  [OK]      manifest/.env.local exists (mode ${mode}, git-ignored)"
      ok=$((ok + 1))
    fi
  else
    echo "  [INFO]    manifest/.env.local not found (copy from manifest/.env.local.example if needed)"
  fi

  echo "=== Toolchain & Host Tools ==="
  if cross="$(detect_arm_cross 2>/dev/null)"; then
    printf '  [OK]      %-24s %s\n' "CROSS_COMPILE" "${cross}"
    ok=$((ok + 1))
  else
    printf '  [MISSING] %-24s not found\n' "CROSS_COMPILE"
    warn=$((warn + 1))
  fi

  if xfel="$(detect_xfel 2>/dev/null)"; then
    printf '  [OK]      %-24s available\n' "xfel"
    ok=$((ok + 1))
    if "${xfel}" version >/dev/null 2>&1; then
      printf '  [OK]      %-24s device attached\n' "FEL target"
    else
      printf '  [INFO]    %-24s not currently in FEL mode\n' "FEL target"
    fi
  else
    printf '  [MISSING] %-24s not found\n' "xfel"
    warn=$((warn + 1))
  fi

  if python3 -c "import serial" >/dev/null 2>&1; then
    printf '  [OK]      %-24s available\n' "pyserial"
    ok=$((ok + 1))
  else
    printf '  [MISSING] %-24s install python3-serial\n' "pyserial"
    warn=$((warn + 1))
  fi

  local tool
  for tool in dtc mkimage shellcheck sparse dt-validate sz rz; do
    if command -v "${tool}" >/dev/null 2>&1; then
      printf '  [OK]      %-24s available\n' "${tool}"
      ok=$((ok + 1))
    else
      printf '  [INFO]    %-24s not installed (optional)\n' "${tool}"
    fi
  done

  echo "=== Zephyr E907 (Optional) ==="
  if [[ -d "${ZEPHYR_VENV}/bin" ]]; then
    printf '  [OK]      %-24s available\n' "ZEPHYR_VENV"
    ok=$((ok + 1))
  else
    printf '  [INFO]    %-24s missing (optional)\n' "ZEPHYR_VENV"
  fi
  if [[ -d "${ZEPHYR_SDK_INSTALL_DIR}" ]]; then
    printf '  [OK]      %-24s available\n' "ZEPHYR_SDK_INSTALL_DIR"
    ok=$((ok + 1))
  else
    printf '  [INFO]    %-24s missing (optional)\n' "ZEPHYR_SDK_INSTALL_DIR"
  fi

  echo "=== Serial Consoles ==="
  if doctor_check_serial "UART0_DEV" "${UART0_DEV:-}"; then ok=$((ok + 1)); else warn=$((warn + 1)); fi
  if doctor_check_serial "UART2_DEV" "${UART2_DEV:-}"; then ok=$((ok + 1)); else warn=$((warn + 1)); fi

  local -a found_devs=()
  shopt -s nullglob
  found_devs=(/dev/ttyACM* /dev/ttyUSB*)
  shopt -u nullglob
  if (( ${#found_devs[@]} > 0 )); then
    printf '  [INFO]    %-24s %s\n' "detected tty devices" "${found_devs[*]}"
  else
    printf '  [INFO]    %-24s none\n' "detected tty devices"
  fi

  if [[ -n "${SERIAL_LOGIN_PASS:-}" ]]; then
    printf '  [OK]      %-24s set (hidden)\n' "SERIAL_LOGIN_PASS"
  else
    printf '  [INFO]    %-24s not set (optional)\n' "SERIAL_LOGIN_PASS"
  fi

  echo "=== PXE Boot ==="
  if doctor_check_env_value "PXE_SSH_HOST" "${PXE_SSH_HOST:-}"; then ok=$((ok + 1)); fi
  if doctor_check_env_value "PXE_SERVER_IP" "${PXE_SERVER_IP:-}"; then ok=$((ok + 1)); fi
  if doctor_check_env_value "PXE_TFTP_DIR" "${PXE_TFTP_DIR:-}"; then ok=$((ok + 1)); fi
  if doctor_check_env_value "PXE_NFS_DIR" "${PXE_NFS_DIR:-}"; then ok=$((ok + 1)); fi

  echo "Summary: ${ok} OK, ${warn} missing/warn (optional INFO items not counted)."
}
