#!/usr/bin/env bash
set -euo pipefail

# Read-only pre-push parity audit for the T153 mainline workspace.
# Discovers repo directories from manifest/default.xml and base-* tags.
# Never modifies any repository or reads manifest/.env.local.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ROOT="${T153_MAINLINE_DIR:-$(cd "${SCRIPT_DIR}/../../../../.." && pwd)}"
M="${ROOT}/manifest"

parse_manifest_projects() {
  local xml="$1" content tag name rel
  content="$(<"${xml}")"
  while [[ "${content}" == *"<!--"*"-->"* ]]; do
    content="${content%%<!--*}${content#*-->}"
  done
  while [[ "${content}" =~ \<project[[:space:]]([^>]*) ]]; do
    tag="${BASH_REMATCH[1]}"
    content="${content#*"${BASH_REMATCH[0]}"}"
    name=""
    rel=""
    [[ "${tag}" =~ (^|[[:space:]])name=\"([^\"]+)\" ]] && name="${BASH_REMATCH[2]}"
    [[ "${tag}" =~ (^|[[:space:]])path=\"([^\"]+)\" ]] && rel="${BASH_REMATCH[2]}"
    [[ -n "${name}" && -n "${rel}" ]] && printf '%s=%s\n' "${name}" "${rel}"
  done | sort
}

default_map="$(parse_manifest_projects "${M}/default.xml")"
dev_map="$(parse_manifest_projects "${M}/dev.xml")"

project_dir() {
  local name="$1" rel
  rel="$(awk -F= -v k="${name}" '$1 == k { print $2; exit }' <<<"${default_map}")"
  if [[ -z "${rel}" || ! -e "${ROOT}/${rel}/.git" ]]; then
    echo "ERROR: missing git repo for '${name}' (path='${rel}')" >&2
    exit 1
  fi
  echo "${ROOT}/${rel}"
}

find_unique_dir() {
  local pattern="$1"
  local label="$2"
  local matches=()
  local path
  shopt -s nullglob
  for path in ${pattern}; do
    [[ -d "${path}" ]] || continue
    matches+=("${path}")
  done
  shopt -u nullglob
  if [[ "${#matches[@]}" -ne 1 ]]; then
    echo "ERROR: expected exactly 1 ${label} directory matching '${pattern}', found ${#matches[@]}" >&2
    exit 1
  fi
  echo "${matches[0]}"
}

resolve_base_ref() {
  local dir="$1"
  local fallback="$2"
  local tag=""
  tag="$(git -C "${dir}" tag --merged HEAD --sort=-version:refname -l 'base-*' | head -n 1 || true)"
  if [[ -n "${tag}" ]]; then
    echo "${tag}"
    return 0
  fi
  if [[ -n "${fallback}" ]] && git -C "${dir}" rev-parse --verify -q "${fallback}" >/dev/null; then
    echo "${fallback}"
    return 0
  fi
  echo ""
}

L="$(project_dir "linux-sun8i-t153")"
U="$(project_dir "u-boot-sun8i-t153")"
Z="$(project_dir "zephyr-sun8i-t153")"
A="$(project_dir "armbian-sun8i-t153")"
B="$(project_dir "buildroot-sun8i-t153")"

ARMBIAN_LINUX_PATCHES="$(find_unique_dir "${A}/kernel/archive/sun8i-t153-*" "Armbian Linux patch")"
ARMBIAN_UBOOT_PATCHES="${A}/u-boot/u-boot-sun8i-t153"
BR2_LINUX_PATCHES="${B}/board/alientek/atk-dlt153s/patches/linux"
BR2_UBOOT_PATCHES="${B}/board/alientek/atk-dlt153s/patches/uboot"

L_BASE="$(resolve_base_ref "${L}" "")"
U_BASE="$(resolve_base_ref "${U}" "")"
Z_BASE="$(resolve_base_ref "${Z}" "")"
A_BASE="$(resolve_base_ref "${A}" "origin/main")"
B_BASE="$(resolve_base_ref "${B}" "origin/main")"
M_BASE="$(resolve_base_ref "${M}" "origin/main")"

fail=0

echo "=== 1. Repo Status, Commit Counts, Leftover fixup!, diff --check ==="
for spec in \
  "${L}:${L_BASE}:code" \
  "${U}:${U_BASE}:code" \
  "${Z}:${Z_BASE}:code" \
  "${A}:${A_BASE}:patches" \
  "${B}:${B_BASE}:patches" \
  "${M}:${M_BASE}:code"; do
  IFS=: read -r dir base kind <<<"${spec}"
  repo="$(basename "${dir}")"
  [[ -e "${dir}/.git" ]] || { echo "SKIP ${repo} (missing)"; continue; }

  echo "--- ${repo} ---"
  git -C "${dir}" status -sb
  if [[ -n "$(git -C "${dir}" status --porcelain)" ]]; then
    echo "WARN: ${repo} has uncommitted changes"
    fail=1
  fi
  if [[ -n "${base}" ]] && git -C "${dir}" rev-parse --verify -q "${base}" >/dev/null; then
    cnt="$(git -C "${dir}" rev-list --count "${base}..HEAD")"
    fix="$(git -C "${dir}" log --oneline "${base}..HEAD" | grep -cE '^[0-9a-f]+ fixup! ' || true)"
    echo "commits(${base}..HEAD): ${cnt} | fixups: ${fix}"
    if [[ "${fix}" -ne 0 ]]; then
      echo "FAIL: ${repo} still has ${fix} fixup! commit(s)"
      fail=1
    fi
    if [[ "${kind}" == "code" ]]; then
      if git -C "${dir}" diff --check "${base}..HEAD"; then
        echo "diff --check: OK"
      else
        echo "FAIL: ${repo} diff --check failed"
        fail=1
      fi
    else
      if git -C "${dir}" diff --check "${base}..HEAD" -- ':!*.patch'; then
        echo "diff --check (excl .patch): OK"
      else
        echo "FAIL: ${repo} diff --check (excl .patch) failed"
        fail=1
      fi
    fi
  else
    echo "WARN: base ref not found in ${repo}"
    fail=1
  fi
done

echo "=== 2. Patch Series Parity (read-only temp export) ==="
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
git -C "${L}" format-patch -q -o "${TMP_DIR}/linux" "${L_BASE}..HEAD"
git -C "${U}" format-patch -q -o "${TMP_DIR}/uboot" "${U_BASE}..HEAD"

for pair in \
  "${TMP_DIR}/linux:${ARMBIAN_LINUX_PATCHES}:armbian linux" \
  "${TMP_DIR}/linux:${BR2_LINUX_PATCHES}:br2 linux" \
  "${TMP_DIR}/uboot:${ARMBIAN_UBOOT_PATCHES}:armbian uboot" \
  "${TMP_DIR}/uboot:${BR2_UBOOT_PATCHES}:br2 uboot"; do
  IFS=: read -r src dst label <<<"${pair}"
  if diff -rq "${src}" "${dst}"; then
    echo "MATCH  ${label} ($(find "${src}" -name '*.patch' | wc -l) files)"
  else
    echo "DIFF   ${label}"
    fail=1
  fi
done

check_single_patch_commit() {
  local dir="$1" range="$2" label="$3"
  shift 3
  local commits count
  commits="$(git -C "${dir}" log --oneline "${range}" -- "$@")"
  count="$(printf '%s\n' "${commits}" | grep -c . || true)"
  if [[ "${count}" -eq 1 ]]; then
    echo "OK     ${label} single patch-series commit (${commits})"
  else
    echo "FAIL:  ${label} has ${count} commit(s) touching exported patches (expected 1):"
    printf '%s\n' "${commits}"
    fail=1
  fi
}

check_single_patch_commit "${A}" "HEAD" "armbian" "${ARMBIAN_LINUX_PATCHES}" "${ARMBIAN_UBOOT_PATCHES}"
check_single_patch_commit "${B}" "HEAD" "br2" "${BR2_LINUX_PATCHES}" "${BR2_UBOOT_PATCHES}"

echo "=== 3. Linux vs U-Boot DTS & dt-bindings Parity (dynamic from git diff) ==="
checked=0
while IFS= read -r lf; do
  [[ -n "${lf}" ]] || continue
  case "${lf}" in
    arch/arm/boot/dts/*.dts|arch/arm/boot/dts/*.dtsi|arch/arm/boot/dts/*.dtso)
      uf="dts/upstream/src/arm/${lf#arch/arm/boot/dts/}"
      ;;
    include/dt-bindings/*.h)
      uf="dts/upstream/${lf}"
      ;;
    *)
      continue
      ;;
  esac
  checked=$((checked + 1))
  if [[ -f "${U}/${uf}" ]] && cmp -s "${L}/${lf}" "${U}/${uf}"; then
    echo "MATCH  ${lf}"
  else
    echo "DIFF   ${lf} <-> ${uf}"
    fail=1
  fi
done < <(git -C "${L}" diff --diff-filter=AM --name-only "${L_BASE}..HEAD")

while IFS= read -r lf; do
  [[ -n "${lf}" ]] || continue
  [[ "${lf}" == Documentation/devicetree/bindings/*.yaml ]] || continue
  uf="dts/upstream/Bindings/${lf#Documentation/devicetree/bindings/}"
  checked=$((checked + 1))
  if [[ -f "${U}/${uf}" ]] && cmp -s "${L}/${lf}" "${U}/${uf}"; then
    echo "MATCH  ${lf}"
  else
    echo "DIFF   ${lf} <-> ${uf}"
    fail=1
  fi
done < <(git -C "${L}" diff --diff-filter=A --name-only "${L_BASE}..HEAD")

echo "checked ${checked} dynamically discovered DTS/binding files"

echo "=== 4. Manifest & Docs Version Parity ==="
if diff -u <(printf '%s\n' "${default_map}") <(printf '%s\n' "${dev_map}"); then
  echo "MATCH  default.xml <-> dev.xml project paths"
else
  echo "FAIL: default.xml and dev.xml project paths differ"
  fail=1
fi

expected_dirs="$(printf '%s\n' "${default_map}" | cut -d= -f2)"
while IFS= read -r proj_dir; do
  [[ -n "${proj_dir}" ]] || continue
  case "${proj_dir}" in
    manifest|upstream/zephyr-modules/*) continue ;;
  esac
  if [[ -d "${ROOT}/${proj_dir}" ]]; then
    if ! grep -Fq "\`${proj_dir}/\`" "${M}/README.md"; then
      echo "FAIL: README.md Workspace Layout missing '${proj_dir}/'"
      fail=1
    fi
  else
    echo "FAIL: manifest path missing on disk: ${proj_dir}"
    fail=1
  fi
done <<< "${expected_dirs}"

stale_hits=0
while IFS= read -r tok; do
  [[ -n "${tok}" ]] || continue
  if ! grep -Fxq "${tok}" <<<"${expected_dirs}"; then
    echo "FAIL: stale versioned dir '${tok}' in README.md or docs/"
    stale_hits=$((stale_hits + 1))
    fail=1
  fi
done < <(grep -rohE '(linux|u-boot|buildroot|br2|armbian-build|armbian|zephyr)-[0-9]+(\.[0-9]+)+' "${M}/README.md" "${M}/docs" | sort -u || true)
if [[ "${stale_hits}" -eq 0 ]]; then
  echo "MATCH  README.md & docs/*.md have no stale versioned repo dirs"
fi

echo "=== 5. Privacy Check (metadata only) ==="
if [[ -f "${M}/.env.local" ]]; then
  echo ".env.local mode: $(stat -c '%a' "${M}/.env.local")"
  if git -C "${M}" ls-files --error-unmatch .env.local >/dev/null 2>&1; then
    echo "FAIL: .env.local is tracked by git!"
    fail=1
  else
    echo ".env.local git-ignored: OK"
  fi
fi

if [[ "${fail}" -ne 0 ]]; then
  echo "RESULT: FAILED (see issues above)" >&2
  exit 1
fi
echo "RESULT: ALL CHECKS PASSED"
