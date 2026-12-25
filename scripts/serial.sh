# shellcheck shell=bash

# Serial console launcher helpers (sourced by build.sh).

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

cmd_serial() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    uart0|uart2)
      local baud="${1:-115200}"
      [[ "${baud}" =~ ^[0-9]+$ ]] || die "Invalid baud rate '${baud}'"
      command -v picocom >/dev/null 2>&1 || die "picocom not found. See docs/setup.md#5-review-schema--on-board-verification-tools-optional."
      local dev
      dev="$(resolve_serial_dev "${sub}")"
      exec picocom -b "${baud}" "${dev}"
      ;;
    help|-h|--help)
      usage_serial
      ;;
    *)
      usage_serial >&2
      die "Unknown serial target '${sub}'"
      ;;
  esac
}
