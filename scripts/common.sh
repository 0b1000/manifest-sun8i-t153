# shellcheck shell=bash

# Shared helpers for build.sh (sourced only; do not execute directly).

die() {
  echo "ERROR: $*" >&2
  exit 1
}

confirm_yes() {
  local assume_yes="${1:-0}"
  if [[ "${assume_yes}" == "1" ]]; then
    return 0
  fi
  local confirm
  read -r -p "Type YES to continue: " confirm
  [[ "${confirm}" == "YES" ]] || die "Aborted."
}

detect_arm_cross() {
  if [[ -n "${CROSS_COMPILE:-}" ]]; then
    echo "${CROSS_COMPILE}"
    return 0
  fi
  if [[ -x "${BR2_OUT}/host/bin/arm-none-linux-gnueabihf-gcc" ]]; then
    echo "${BR2_OUT}/host/bin/arm-none-linux-gnueabihf-"
    return 0
  fi
  if command -v arm-linux-gnueabihf-gcc >/dev/null 2>&1; then
    echo "arm-linux-gnueabihf-"
    return 0
  fi
  if command -v arm-none-linux-gnueabihf-gcc >/dev/null 2>&1; then
    echo "arm-none-linux-gnueabihf-"
    return 0
  fi
  die "ARMv7 cross-compiler not found. Install gcc-arm-linux-gnueabihf or set CROSS_COMPILE."
}

detect_xfel() {
  if [[ -n "${XFEL_BIN:-}" ]]; then
    [[ -x "${XFEL_BIN}" ]] || die "XFEL_BIN is not executable: ${XFEL_BIN}"
    echo "${XFEL_BIN}"
    return 0
  fi
  if command -v xfel >/dev/null 2>&1; then
    command -v xfel
    return 0
  fi
  if [[ -x "${HOME}/.local/bin/xfel" ]]; then
    echo "${HOME}/.local/bin/xfel"
    return 0
  fi
  if [[ -x "${MAINLINE_DIR}/xfel/xfel" ]]; then
    echo "${MAINLINE_DIR}/xfel/xfel"
    return 0
  fi
  die "xfel not found. See docs/setup.md#2-armv7-toolchain--xfel."
}

resolve_base_tag() {
  local repo="$1" allow_fetch="${2:-0}"
  local tags tag
  tags="$(git -C "${repo}" tag --merged HEAD --sort=-version:refname -l 'base-*')"
  tag="${tags%%$'\n'*}"
  if [[ -n "${tag}" ]]; then
    echo "${tag}"
    return 0
  fi
  if [[ "$(git -C "${repo}" rev-parse --is-shallow-repository 2>/dev/null || echo false)" == "true" ]]; then
    die "${repo} is a shallow clone (clone-depth=\"1\") and lacks a base-* tag. Switch to dev.xml (repo init -m dev.xml && repo sync -j4) or unshallow and fetch tags."
  fi
  if [[ "${allow_fetch}" == "1" ]] && \
     git -C "${repo}" remote get-url github >/dev/null 2>&1; then
    git -C "${repo}" fetch -q --tags github 2>/dev/null || true
    tags="$(git -C "${repo}" tag --merged HEAD --sort=-version:refname -l 'base-*')"
    tag="${tags%%$'\n'*}"
    if [[ -n "${tag}" ]]; then
      echo "${tag}"
      return 0
    fi
  fi
  die "No merged base-* tag found in ${repo}. Fetch tags or switch to dev.xml."
}

assert_safe_rm_target() {
  local target="$1"
  local norm_target norm_home norm_mainline
  [[ -n "${target}" ]] || die "Refusing to remove empty path."
  [[ "${target}" != "/" ]] || die "Refusing to remove '/'."
  norm_target="$(readlink -m -- "${target}")"
  norm_home="$(readlink -m -- "${HOME:-}")"
  norm_mainline="$(readlink -m -- "${MAINLINE_DIR}")"
  [[ -n "${norm_target}" && "${norm_target}" != "/" ]] || die "Refusing unsafe rm target: ${target}"
  if [[ -n "${norm_home}" && "${norm_target}" == "${norm_home}" ]]; then
    die "Refusing to remove HOME directory: ${target}"
  fi
  if [[ "${norm_target}" == "${norm_mainline}" ]]; then
    die "Refusing to remove MAINLINE_DIR: ${target}"
  fi
  case "${norm_mainline}/" in
    "${norm_target}/"*)
      die "Refusing to remove parent of MAINLINE_DIR: ${target}"
      ;;
  esac
}

run_kconfig_make() {
  local src_dir="$1" out_dir="$2"
  shift 2
  if [[ "${1:-}" == "--" ]]; then
    shift
  fi
  local cross
  cross="$(detect_arm_cross)"
  mkdir -p "${out_dir}"
  make -C "${src_dir}" ARCH=arm CROSS_COMPILE="${cross}" O="${out_dir}" "$@"
}

build_kconfig_project() {
  local src_dir="$1" out_dir="$2" defconfig="$3" fragment="$4"
  shift 4
  local cross
  cross="$(detect_arm_cross)"
  echo "Using CROSS_COMPILE=${cross}"
  mkdir -p "${out_dir}"
  make -C "${src_dir}" ARCH=arm CROSS_COMPILE="${cross}" O="${out_dir}" "${defconfig}"
  if [[ -n "${fragment}" ]]; then
    "${src_dir}/scripts/kconfig/merge_config.sh" -m -O "${out_dir}" \
      "${out_dir}/.config" \
      "${fragment}"
    make -C "${src_dir}" ARCH=arm CROSS_COMPILE="${cross}" O="${out_dir}" olddefconfig
  fi
  make -C "${src_dir}" ARCH=arm CROSS_COMPILE="${cross}" O="${out_dir}" -j"${JOBS}" "$@"
}
