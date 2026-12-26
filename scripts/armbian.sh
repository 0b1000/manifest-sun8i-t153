# shellcheck shell=bash

# Armbian (armbian-build-26.11) actions (sourced by build.sh).

armbian_build() {
  local target="${1:-all}"
  (
    cd "${ARMBIAN_DIR}"
    case "${target}" in
      all)
        ./compile.sh BOARD=atk-dlt153s-nand BRANCH=current RELEASE=trixie \
          BUILD_MINIMAL=yes BUILD_DESKTOP=no KERNEL_CONFIGURE=no \
          COMPRESS_OUTPUTIMAGE="sha,xz" \
          PREFER_DOCKER=no SYNC_CLOCK=no KERNEL_GIT=shallow PESTER_TERMINAL=no \
          < /dev/null 2>&1 | cat
        ;;
      kernel)
        ./compile.sh kernel BOARD=atk-dlt153s-nand BRANCH=current \
          KERNEL_CONFIGURE=no PREFER_DOCKER=no SYNC_CLOCK=no \
          KERNEL_GIT=shallow PESTER_TERMINAL=no < /dev/null 2>&1 | cat
        ;;
      uboot)
        ./compile.sh uboot BOARD=atk-dlt153s-nand BRANCH=current \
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
  (cd "${ARMBIAN_DIR}" && ./compile.sh "$@")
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
