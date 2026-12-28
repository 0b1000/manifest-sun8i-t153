# shellcheck shell=bash

# Pure pyserial console and non-interactive CI/AI helpers (sourced by build.sh).

resolve_serial_dev() {
  local target="$1"
  local var="" dev=""
  case "${target}" in
    uart0) var="UART0_DEV"; dev="${UART0_DEV:-}" ;;
    uart2) var="UART2_DEV"; dev="${UART2_DEV:-}" ;;
    *)     die "Unknown serial target '${target}' (expected: uart0 or uart2)" ;;
  esac
  [[ -n "${dev}" ]] || die "${var} is not set. Configure it in manifest/.env.local (prefer /dev/serial/by-id/...)."
  [[ -e "${dev}" ]] || die "Serial device not found for ${target}: ${dev}"
  [[ -r "${dev}" && -w "${dev}" ]] || die "No read/write access to ${dev} (ensure your user is in the 'dialout' group)."
  echo "${dev}"
}

validate_baud() {
  [[ "$1" =~ ^[0-9]+$ ]] || die "Invalid baud rate '$1'"
}

serial_cli() {
  python3 "${SCRIPT_DIR}/scripts/serial_cli.py" "$@"
}

# Run serial_cli while streaming stdout and storing captured text in SERIAL_CAPTURED.
serial_capture() {
  local tmp rc=0
  tmp="$(mktemp)"
  serial_cli "$@" > "${tmp}" || rc=$?
  cat "${tmp}"
  # shellcheck disable=SC2034
  SERIAL_CAPTURED="$(<"${tmp}")"
  rm -f "${tmp}"
  return "${rc}"
}

# Wait until U-Boot reaches '=> ' (intercepting 'Hit any key to stop autoboot' if seen).
serial_wait_uboot() {
  local dev="$1" baud="$2" timeout="$3"
  serial_capture wait --dev "${dev}" --baud "${baud}" --timeout "${timeout}" \
    '--pattern==> ' '--pattern=Hit any key to stop autoboot'
  if [[ "${SERIAL_CAPTURED}" == *"Hit any key to stop autoboot"* ]]; then
    serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd= " '--wait==> ' --timeout 5 >/dev/null
  fi
}

# Probe active UART0 prompt; intercepts autoboot if needed and sets SERIAL_PROMPT.
serial_probe_prompt() {
  local dev="$1" baud="$2"
  local probe
  probe="$(serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd=" \
    '--wait==> ' '--wait=# ' '--wait=$ ' '--wait=login:' \
    '--wait=Hit any key to stop autoboot' --timeout 4 || true)"

  if [[ "${probe}" == *"Hit any key to stop autoboot"* ]]; then
    serial_cli exec --dev "${dev}" --baud "${baud}" "--cmd= " '--wait==> ' --timeout 5 >/dev/null
    SERIAL_PROMPT="uboot"
    return 0
  fi

  # shellcheck disable=SC2034
  case "${probe}" in
    *"=> "*)          SERIAL_PROMPT="uboot" ;;
    *"# "*|*"$ "*)    SERIAL_PROMPT="linux" ;;
    *"login:"*)       SERIAL_PROMPT="login" ;;
    *)                SERIAL_PROMPT="unknown" ;;
  esac
}

# Log in at a Linux 'login:' prompt using SERIAL_LOGIN_USER (default: root)
# and optional SERIAL_LOGIN_PASS (only sent via stdin if 'Password:' appears).
serial_login() {
  local dev="$1" baud="$2"
  local user="${SERIAL_LOGIN_USER:-root}"
  local pass="${SERIAL_LOGIN_PASS:-}"
  echo "[serial] Detected login prompt; logging in as '${user}'..." >&2
  serial_capture exec --dev "${dev}" --baud "${baud}" "--cmd=${user}" \
    '--wait=# ' '--wait=$ ' '--wait=Password:' '--wait=Login incorrect' '--wait=login:' \
    --timeout 8 || die "Timed out waiting for prompt after sending username '${user}'."
  if [[ "${SERIAL_CAPTURED}" == *"Password:"* ]]; then
    [[ -n "${pass}" ]] || \
      die "Board requested a password for '${user}'; set SERIAL_LOGIN_PASS in manifest/.env.local."
    serial_capture exec --dev "${dev}" --baud "${baud}" --stdin \
      '--wait=# ' '--wait=$ ' '--wait=Login incorrect' '--wait=login:' \
      --timeout 8 <<< "${pass}" || die "Timed out waiting for shell prompt after sending password."
  fi
  if [[ "${SERIAL_CAPTURED}" == *"Login incorrect"* || "${SERIAL_CAPTURED}" == *"login:"* ]]; then
    die "Automatic login failed for '${user}'."
  fi
  if [[ "${SERIAL_CAPTURED}" != *"# "* && "${SERIAL_CAPTURED}" != *"$ "* ]]; then
    die "Did not reach a Linux shell prompt after logging in as '${user}'."
  fi
}

serial_zmodem() {
  python3 "${SCRIPT_DIR}/scripts/serial_zmodem.py" "$@"
}

# Ensure UART is at a Linux shell prompt (auto-logging in if at login:).
serial_ensure_linux_shell() {
  local dev="$1" baud="$2"
  serial_probe_prompt "${dev}" "${baud}"
  case "${SERIAL_PROMPT}" in
    linux) ;;
    login) serial_login "${dev}" "${baud}" ;;
    uboot) die "Target is at U-Boot prompt (=> ); ZMODEM send/recv requires a Linux shell." ;;
    *)     die "No Linux shell prompt detected on ${dev} @ ${baud}." ;;
  esac
}

cmd_serial() {
  local sub="${1:-help}"
  shift || true
  local target dev baud="${SERIAL_BAUD:-115200}" max_baud="${SERIAL_MAX_BAUD:-4000000}" auto_baud=1
  local timeout="" cmd="" escape=0 no_verify=0
  local -a patterns=() positional=()

  case "${sub}" in
    uart0|uart2)
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --baud) baud="${2:?missing value for --baud}"; shift 2 ;;
          *)      die "Unknown option '$1' for serial ${sub} (expected: --baud R)" ;;
        esac
      done
      validate_baud "${baud}"
      dev="$(resolve_serial_dev "${sub}")"
      exec python3 "${SCRIPT_DIR}/scripts/serial_cli.py" term --dev "${dev}" --baud "${baud}"
      ;;
    wait)
      [[ $# -ge 2 ]] || die "Usage: ./build.sh serial wait <uart0|uart2> <pattern> [--timeout SEC] [--baud BAUD]"
      target="$1"; shift
      patterns+=("$1"); shift
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --timeout) timeout="${2:?missing value for --timeout}"; shift 2 ;;
          --baud)    baud="${2:?missing value for --baud}"; shift 2 ;;
          --pattern) patterns+=("${2:?missing value for --pattern}"); shift 2 ;;
          *)         die "Unknown option '$1' for serial wait" ;;
        esac
      done
      validate_baud "${baud}"
      dev="$(resolve_serial_dev "${target}")"
      local -a args=(wait --dev "${dev}" --baud "${baud}")
      local p
      for p in "${patterns[@]}"; do args+=("--pattern=${p}"); done
      [[ -n "${timeout}" ]] && args+=(--timeout "${timeout}")
      serial_cli "${args[@]}"
      ;;
    exec)
      [[ $# -ge 2 ]] || die "Usage: ./build.sh serial exec <uart0|uart2> <cmd> [--wait PAT] [--timeout SEC] [--baud BAUD]"
      target="$1"; shift
      cmd="$1"; shift
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --timeout) timeout="${2:?missing value for --timeout}"; shift 2 ;;
          --baud)    baud="${2:?missing value for --baud}"; shift 2 ;;
          --wait)    patterns+=("${2:?missing value for --wait}"); shift 2 ;;
          *)         die "Unknown option '$1' for serial exec" ;;
        esac
      done
      validate_baud "${baud}"
      dev="$(resolve_serial_dev "${target}")"
      local -a args=(exec --dev "${dev}" --baud "${baud}" "--cmd=${cmd}")
      local p
      for p in "${patterns[@]}"; do args+=("--wait=${p}"); done
      [[ -n "${timeout}" ]] && args+=(--timeout "${timeout}")
      serial_cli "${args[@]}"
      ;;
    send|recv)
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --baud)         baud="${2:?missing value for --baud}"; shift 2 ;;
          --max-baud)     max_baud="${2:?missing value for --max-baud}"; shift 2 ;;
          --no-auto-baud) auto_baud=0; shift ;;
          --timeout)      timeout="${2:?missing value for --timeout}"; shift 2 ;;
          --escape)       escape=1; shift ;;
          --no-verify)    no_verify=1; shift ;;
          --)             shift; while [[ $# -gt 0 ]]; do positional+=("$1"); shift; done ;;
          -*)             die "Unknown option '$1' for serial ${sub}" ;;
          *)              positional+=("$1"); shift ;;
        esac
      done
      if (( ${#positional[@]} < 2 || ${#positional[@]} > 3 )); then
        if [[ "${sub}" == "send" ]]; then
          die "Usage: ./build.sh serial send <uart0|uart2> <local-file> [remote-path] [--baud R] [--max-baud R] [--no-auto-baud] [--timeout S] [--escape] [--no-verify]"
        else
          die "Usage: ./build.sh serial recv <uart0|uart2> <remote-file> [local-path] [--baud R] [--max-baud R] [--no-auto-baud] [--timeout S] [--escape] [--no-verify]"
        fi
      fi
      target="${positional[0]}"
      local src="${positional[1]}" dst="${positional[2]:-}"
      validate_baud "${baud}"
      validate_baud "${max_baud}"
      dev="$(resolve_serial_dev "${target}")"
      if [[ "${sub}" == "send" ]]; then
        [[ -f "${src}" ]] || die "Local file not found: ${src}"
        command -v sz >/dev/null 2>&1 || die "Host 'sz' not found. Install 'lrzsz' (sudo apt-get install lrzsz)."
      else
        command -v rz >/dev/null 2>&1 || die "Host 'rz' not found. Install 'lrzsz' (sudo apt-get install lrzsz)."
      fi
      serial_ensure_linux_shell "${dev}" "${baud}"
      local -a args=("${sub}" --dev "${dev}" --baud "${baud}" --max-baud "${max_baud}")
      if [[ "${sub}" == "send" ]]; then
        args+=("--local-file=${src}")
        [[ -n "${dst}" ]] && args+=("--remote-path=${dst}")
      else
        args+=("--remote-file=${src}")
        [[ -n "${dst}" ]] && args+=("--local-path=${dst}")
      fi
      (( auto_baud == 0 )) && args+=(--no-auto-baud)
      [[ -n "${timeout}" ]] && args+=(--timeout "${timeout}")
      (( escape == 1 )) && args+=(--escape)
      (( no_verify == 1 )) && args+=(--no-verify)
      serial_zmodem "${args[@]}"
      ;;
    help|-h|--help)
      usage_serial
      ;;
    *)
      usage_serial >&2
      die "Unknown serial command '${sub}'"
      ;;
  esac
}
