# shellcheck shell=bash

# Buildroot actions (sourced by build.sh).

buildroot_make() {
  local mode="${BR2_MODE:-local}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) mode="${2:?missing value for --mode}"; shift 2 ;;
      --)     shift; break ;;
      *)      break ;;
    esac
  done
  local override_args=()
  case "${mode}" in
    local) override_args=("BR2_PACKAGE_OVERRIDE_FILE=${BR2_EXT_DIR}/local.mk") ;;
    tar)   ;;
    *)     die "Unknown buildroot mode '${mode}' (expected: local or tar)" ;;
  esac
  local e907_fw="${BR2_SUN8I_T153_E907_FW:-}"
  if [[ -z "${e907_fw}" && -f "${ZEPHYR_OUT}/amp_rv0.bin" ]]; then
    e907_fw="${ZEPHYR_OUT}/amp_rv0.bin"
  fi
  mkdir -p "${BR2_OUT}"
  BR2_SUN8I_T153_E907_FW="${e907_fw}" make -C "${BR2_DIR}" \
    O="${BR2_OUT}" \
    BR2_EXTERNAL="${BR2_EXT_DIR}" \
    ${override_args[@]+"${override_args[@]}"} \
    "$@"
}

buildroot_build() {
  local mode="${BR2_MODE:-local}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) mode="${2:?missing value for --mode}"; shift 2 ;;
      *)      die "Unknown option '$1' for buildroot build (expected: --mode local|tar)" ;;
    esac
  done
  case "${mode}" in
    local|tar) ;;
    *) die "Unknown buildroot mode '${mode}' (expected: local or tar)" ;;
  esac
  buildroot_make --mode "${mode}" alientek_atk_dlt153s_defconfig
  # Buildroot's top-level Makefile is .NOTPARALLEL; pass parallelism via BR2_JLEVEL
  # instead of -j to avoid "warning: -j1 forced in submake: resetting jobserver mode."
  buildroot_make --mode "${mode}" "BR2_JLEVEL=${JOBS}"
  echo "OK: ${BR2_OUT}/images/"
}

buildroot_clean() {
  assert_safe_rm_target "${BR2_OUT}"
  rm -rf -- "${BR2_OUT}"
  echo "Cleaned: buildroot (${BR2_OUT})"
}

cmd_buildroot() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    build)           buildroot_build "$@" ;;
    make)            buildroot_make "$@" ;;
    clean)           buildroot_clean ;;
    help|-h|--help)  usage_buildroot ;;
    *)               usage_buildroot >&2; die "Unknown buildroot action '${sub}'" ;;
  esac
}
