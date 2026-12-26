# shellcheck shell=bash

# Zephyr E907 (zephyr-4.5) actions (sourced by build.sh).

setup_zephyr_env() {
  [[ -d "${ZEPHYR_VENV}/bin" ]] || die "Zephyr venv not found at ${ZEPHYR_VENV}. See docs/setup.md#4-zephyr-e907-setup."
  [[ -d "${ZEPHYR_SDK_INSTALL_DIR}" ]] || die "Zephyr SDK not found at ${ZEPHYR_SDK_INSTALL_DIR}. See docs/setup.md#4-zephyr-e907-setup."
  export PATH="${ZEPHYR_VENV}/bin:${PATH}"
  export ZEPHYR_SDK_INSTALL_DIR
  export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
  export ZEPHYR_BASE="${ZEPHYR_DIR}"
  export ZEPHYR_MODULES="${ZEPHYR_MOD_DIR}/modules/lib/open-amp;${ZEPHYR_MOD_DIR}/modules/hal/libmetal"
}

prepare_expansion_files() {
  mkdir -p "${OUT_DIR}"
  cat > "${OUT_DIR}/expansion.conf" <<'EOF'
CONFIG_GPIO=y
CONFIG_SPI=y
CONFIG_I2C=y
CONFIG_CAN=y
EOF
  cat > "${OUT_DIR}/expansion.overlay" <<'EOF'
&spi2  { status = "okay"; };
&uart7 { status = "okay"; };
&i2c1  { status = "okay"; };
&i2c4  { status = "okay"; };
&can1  { status = "okay"; };
EOF
}

configure_zephyr_one() {
  local name="$1" src="$2" bdir="$3"
  shift 3
  echo "=== Configuring Zephyr target: ${name} ==="
  cmake -B "${bdir}" -S "${src}" -GNinja \
    -DBOARD=atk_dlt153s_nand/t153/e907 \
    -DZEPHYR_MODULES="${ZEPHYR_MODULES}" \
    "$@"
}

build_zephyr_one() {
  local name="$1" src="$2" bdir="$3"
  shift 3
  configure_zephyr_one "${name}" "${src}" "${bdir}" "$@"
  cmake --build "${bdir}"
}

build_zephyr_fw() {
  local src="$1" bdir="$2" label="$3"
  local strip_bin="${ZEPHYR_SDK_INSTALL_DIR}/gnu/riscv64-zephyr-elf/bin/riscv64-zephyr-elf-strip"
  [[ -d "${src}" ]] || die "Zephyr app directory not found: ${src}"
  [[ -f "${src}/CMakeLists.txt" ]] || die "Missing CMakeLists.txt in Zephyr app directory: ${src}"
  [[ -x "${strip_bin}" ]] || die "Zephyr strip tool is not executable: ${strip_bin}"
  build_zephyr_one "${label}" "${src}" "${bdir}"
  "${strip_bin}" -o "${OUT_DIR}/amp_rv0.bin" "${bdir}/zephyr/zephyr.elf"
  echo "OK: ${OUT_DIR}/amp_rv0.bin"
}

resolve_zephyr_default() {
  local target="${1:-}"
  if [[ -z "${target}" ]]; then
    if [[ -n "${ZEPHYR_APP_SRC:-}" ]]; then
      target="${ZEPHYR_APP_SRC}"
    else
      target="rpmsg"
    fi
  fi
  echo "${target}"
}

resolve_zephyr_spec() {
  local target="$1"
  Z_EXTRA=()
  Z_STRIP=0
  case "${target}" in
    hello)
      Z_NAME="hello"
      Z_SRC="${ZEPHYR_DIR}/samples/hello_world"
      Z_BDIR="${OUT_DIR}/zephyr-atk-hello"
      ;;
    rpmsg)
      Z_NAME="rpmsg_echo"
      Z_SRC="${ZEPHYR_DIR}/samples/boards/alientek/atk_dlt153s_nand/rpmsg_echo"
      Z_BDIR="${OUT_DIR}/zephyr-atk-rpmsg-echo"
      Z_STRIP=1
      ;;
    expansion)
      prepare_expansion_files
      Z_NAME="expansion-all-drivers"
      Z_SRC="${ZEPHYR_DIR}/samples/hello_world"
      Z_BDIR="${OUT_DIR}/zephyr-atk-expansion"
      Z_EXTRA=(-DEXTRA_CONF_FILE="${OUT_DIR}/expansion.conf" -DDTC_OVERLAY_FILE="${OUT_DIR}/expansion.overlay")
      ;;
    *)
      [[ -d "${target}" ]] || \
        die "Unknown zephyr target '${target}' (expected: rpmsg, hello, expansion, all, or an app directory)"
      Z_SRC="$(readlink -f -- "${target}")"
      [[ -f "${Z_SRC}/CMakeLists.txt" ]] || die "Missing CMakeLists.txt in Zephyr app directory: ${Z_SRC}"
      Z_NAME="$(basename -- "${Z_SRC}")"
      Z_BDIR="${OUT_DIR}/zephyr-atk-app-${Z_NAME}"
      Z_STRIP=1
      ;;
  esac
}

build_zephyr_target() {
  local target="$1"
  if [[ "${target}" == "all" ]]; then
    build_zephyr_target hello
    build_zephyr_target rpmsg
    build_zephyr_target expansion
    return 0
  fi
  local Z_NAME Z_SRC Z_BDIR Z_STRIP
  local -a Z_EXTRA=()
  resolve_zephyr_spec "${target}"
  if (( Z_STRIP )); then
    build_zephyr_fw "${Z_SRC}" "${Z_BDIR}" "${Z_NAME}"
  else
    build_zephyr_one "${Z_NAME}" "${Z_SRC}" "${Z_BDIR}" ${Z_EXTRA[@]+"${Z_EXTRA[@]}"}
  fi
}

zephyr_build() {
  local target
  target="$(resolve_zephyr_default "${1:-}")"
  if [[ "${target}" != "all" ]]; then
    case "${target}" in
      rpmsg|hello|expansion) ;;
      *)
        [[ -d "${target}" ]] || \
          die "Unknown zephyr target '${target}' (expected: rpmsg, hello, expansion, all, or an app directory)"
        ;;
    esac
  fi
  setup_zephyr_env
  build_zephyr_target "${target}"
}

zephyr_menuconfig() {
  local target Z_NAME Z_SRC Z_BDIR Z_STRIP
  local -a Z_EXTRA=()
  target="$(resolve_zephyr_default "${1:-}")"
  [[ "${target}" != "all" ]] || \
    die "Cannot run menuconfig for 'all' (expected: rpmsg, hello, expansion, or an app directory)"
  resolve_zephyr_spec "${target}"
  setup_zephyr_env
  if [[ ! -f "${Z_BDIR}/build.ninja" ]]; then
    configure_zephyr_one "${Z_NAME}" "${Z_SRC}" "${Z_BDIR}" ${Z_EXTRA[@]+"${Z_EXTRA[@]}"}
  fi
  cmake --build "${Z_BDIR}" --target menuconfig
}

zephyr_clean() {
  assert_safe_rm_target "${OUT_DIR}"
  rm -rf -- "${OUT_DIR}/zephyr-atk-"* "${OUT_DIR}/amp_rv0.bin" "${OUT_DIR}/expansion.conf" "${OUT_DIR}/expansion.overlay"
  echo "Cleaned: zephyr (${OUT_DIR}/zephyr-atk-*, amp_rv0.bin, expansion.*)"
}

cmd_zephyr() {
  local sub="${1:-help}"
  shift || true
  case "${sub}" in
    build)           zephyr_build "$@" ;;
    menuconfig)      zephyr_menuconfig "$@" ;;
    clean)           zephyr_clean ;;
    help|-h|--help)  usage_zephyr ;;
    *)               usage_zephyr >&2; die "Unknown zephyr action '${sub}'" ;;
  esac
}
