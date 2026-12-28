# shellcheck shell=bash

# Armbian actions (sourced by build.sh).

armbian_build() {
  local target="${1:-all}"
  local userpatches="${USERPATCHES_PATH:-${ARMBIAN_EXT_DIR}}"
  (
    cd "${ARMBIAN_DIR}" || return 1
    case "${target}" in
      all)
        ./compile.sh USERPATCHES_PATH="${userpatches}" \
          BOARD=atk-dlt153s BRANCH=current RELEASE=trixie \
          BUILD_MINIMAL=yes BUILD_DESKTOP=no KERNEL_CONFIGURE=no \
          COMPRESS_OUTPUTIMAGE="sha,xz" \
          PREFER_DOCKER=no SYNC_CLOCK=no KERNEL_GIT=shallow PESTER_TERMINAL=no \
          < /dev/null 2>&1 | cat
        ;;
      kernel)
        ./compile.sh kernel USERPATCHES_PATH="${userpatches}" \
          BOARD=atk-dlt153s BRANCH=current \
          KERNEL_CONFIGURE=no PREFER_DOCKER=no SYNC_CLOCK=no \
          KERNEL_GIT=shallow PESTER_TERMINAL=no < /dev/null 2>&1 | cat
        ;;
      uboot)
        ./compile.sh uboot USERPATCHES_PATH="${userpatches}" \
          BOARD=atk-dlt153s BRANCH=current \
          PREFER_DOCKER=no SYNC_CLOCK=no PESTER_TERMINAL=no \
          < /dev/null 2>&1 | cat
        ;;
      *)
        die "Unknown armbian target '${target}' (expected: all, kernel, or uboot)"
        ;;
    esac
  )
}

armbian_exec() {
  if [[ "${1:-}" == "--" ]]; then
    shift
  fi
  [[ $# -gt 0 ]] || die "Usage: ./build.sh armbian exec [--] <compile.sh args...>"
  local arg has_userpatches=0
  local -a extra_args=()
  for arg in "$@"; do
    if [[ "${arg}" == USERPATCHES_PATH=* ]]; then
      has_userpatches=1
      break
    fi
  done
  if [[ "${has_userpatches}" -eq 0 ]]; then
    extra_args=("USERPATCHES_PATH=${USERPATCHES_PATH:-${ARMBIAN_EXT_DIR}}")
  fi
  (cd "${ARMBIAN_DIR}" && ./compile.sh "${extra_args[@]}" "$@")
}

cmd_armbian() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    build)           armbian_build "$@" ;;
    exec)            armbian_exec "$@" ;;
    help|-h|--help)  usage_armbian ;;
    *)               usage_armbian >&2; die "Unknown armbian action '${sub}'" ;;
  esac
}
