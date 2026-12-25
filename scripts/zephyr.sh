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

build_zephyr_target() {
  local target="$1"

  case "${target}" in
    hello)
      build_zephyr_one hello "${ZEPHYR_DIR}/samples/hello_world" "${OUT_DIR}/zephyr-atk-hello"
      ;;
    rpmsg)
      build_zephyr_fw \
        "${ZEPHYR_DIR}/samples/boards/alientek/atk_dlt153s_nand/rpmsg_echo" \
        "${OUT_DIR}/zephyr-atk-rpmsg-echo" \
        rpmsg_echo
      ;;
    expansion)
      prepare_expansion_files
      build_zephyr_one expansion-all-drivers "${ZEPHYR_DIR}/samples/hello_world" \
        "${OUT_DIR}/zephyr-atk-expansion" \
        -DEXTRA_CONF_FILE="${OUT_DIR}/expansion.conf" \
        -DDTC_OVERLAY_FILE="${OUT_DIR}/expansion.overlay"
      ;;
    all)
      build_zephyr_target hello
      build_zephyr_target rpmsg
      build_zephyr_target expansion
      ;;
    *)
      if [[ -d "${target}" ]]; then
        local abs_src app_name
        abs_src="$(readlink -f -- "${target}")"
        app_name="$(basename -- "${abs_src}")"
        build_zephyr_fw "${abs_src}" "${OUT_DIR}/zephyr-atk-app-${app_name}" "${app_name}"
      else
        die "Unknown zephyr target '${target}' (expected: rpmsg, hello, expansion, all, or an app directory)"
      fi
      ;;
  esac
}

zephyr_build() {
  local target
  target="$(resolve_zephyr_default "${1:-}")"
  case "${target}" in
    rpmsg|hello|expansion|all) ;;
    *)
      [[ -d "${target}" ]] || \
        die "Unknown zephyr target '${target}' (expected: rpmsg, hello, expansion, all, or an app directory)"
      ;;
  esac
  setup_zephyr_env
  build_zephyr_target "${target}"
}

zephyr_menuconfig() {
  local target name src bdir extra=()
  target="$(resolve_zephyr_default "${1:-}")"
  case "${target}" in
    hello)
      name="hello"
      src="${ZEPHYR_DIR}/samples/hello_world"
      bdir="${OUT_DIR}/zephyr-atk-hello"
      ;;
    rpmsg)
      name="rpmsg_echo"
      src="${ZEPHYR_DIR}/samples/boards/alientek/atk_dlt153s_nand/rpmsg_echo"
      bdir="${OUT_DIR}/zephyr-atk-rpmsg-echo"
      ;;
    expansion)
      prepare_expansion_files
      name="expansion-all-drivers"
      src="${ZEPHYR_DIR}/samples/hello_world"
      bdir="${OUT_DIR}/zephyr-atk-expansion"
      extra=(-DEXTRA_CONF_FILE="${OUT_DIR}/expansion.conf" -DDTC_OVERLAY_FILE="${OUT_DIR}/expansion.overlay")
      ;;
    all)
      die "Cannot run menuconfig for 'all' (expected: rpmsg, hello, expansion, or an app directory)"
      ;;
    *)
      [[ -d "${target}" ]] || \
        die "Unknown zephyr target '${target}' (expected: rpmsg, hello, expansion, or an app directory)"
      src="$(readlink -f -- "${target}")"
      [[ -f "${src}/CMakeLists.txt" ]] || die "Missing CMakeLists.txt in Zephyr app directory: ${src}"
      name="$(basename -- "${src}")"
      bdir="${OUT_DIR}/zephyr-atk-app-${name}"
      ;;
  esac
  setup_zephyr_env
  if [[ ! -f "${bdir}/build.ninja" ]]; then
    configure_zephyr_one "${name}" "${src}" "${bdir}" ${extra[@]+"${extra[@]}"}
  fi
  cmake --build "${bdir}" --target menuconfig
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
