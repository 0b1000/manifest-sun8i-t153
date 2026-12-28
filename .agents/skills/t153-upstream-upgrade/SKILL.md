---
name: t153-upstream-upgrade
description: >-
  Use this skill when upgrading or syncing any upstream component version in
  the Allwinner T153 (sun8i-t153 / ATK-DLT153S) mainline workspace
  (linux, u-boot, zephyr, armbian-build, buildroot). Covers fetching the new
  upstream tag as a re-rooted base-v* snapshot, diffing old vs new bases,
  migrating existing commits and resolving conflicts, updating downstream
  repos/manifests, and handing off verification to t153-review-fix.
---

# T153 Upstream Version Upgrade Workflow

The three patched private repositories (`src/linux`, `src/u-boot`, `src/zephyr`) use **re-rooted single-commit upstream base snapshots** (`base-v*` is the sole root commit, `shallow=true`). Do **not** run naive `git rebase <upstream-tag>` across unrelated histories. Unmodified upstream frameworks (`upstream/buildroot`, `upstream/armbian-build`) are pinned by tag and paired with external repos (`ext/buildroot`, `ext/armbian`).

See [references/repo-upgrade-guides.md](./references/repo-upgrade-guides.md) for repo remotes and base tags.

## Safety Rules

- Only maintain the latest version per component (deprecate old branches after upgrade); keep a temporary `backup/pre-upgrade-<YYYYMMDD>` branch locally until verification passes.
- Never modify the vendor SDK (`ATK-DLT153S-SDK`), read `manifest/.env.local`, or push/force-push without explicit user confirmation.
- Upgrade bottom-up: `linux` → `u-boot` → `zephyr` (plus module pins) → `buildroot` / `br2` → `armbian-build` / `armbian-sun8i-t153` → `manifest`.

## Workflow

1. **Snapshot & Export**
   - Ensure the repo is clean, create `backup/pre-upgrade-<YYYYMMDD>`, and export current commits:
     ```bash
     PATCH_TMP="$(mktemp -d)"
     git format-patch -o "${PATCH_TMP}" "<old-base>..HEAD"
     ```
2. **Fetch New Base** *(patched core repos `src/linux`, `src/u-boot`, `src/zephyr` only; for unmodified upstream `upstream/buildroot` and `upstream/armbian-build`, skip steps 1–4 and only bump `revision="refs/tags/..."` in `default.xml` and `dev.xml`)*
   - Fetch the target upstream tag at `--depth=1` and create a **re-rooted** snapshot commit preserving the upstream release commit's **exact author, author date, committer, committer date, and raw message** (no `base: ...` rewrite, no local `-s` / `Signed-off-by`), matching `u-boot` (`Prepare v2026.10`) and `zephyr` (`release: Zephyr 4.5.1`):
     ```bash
     git fetch --depth=1 <upstream-remote> "refs/tags/<new-tag>:refs/tags/<new-tag>"
     UPSTREAM_COMMIT="$(git rev-parse "<new-tag>^{commit}")"
     MSG_TMP="$(mktemp)"
     git show -s --format=%B "${UPSTREAM_COMMIT}" > "${MSG_TMP}"
     ROOT_COMMIT="$(
       GIT_AUTHOR_NAME="$(git show -s --format=%an "${UPSTREAM_COMMIT}")" \
       GIT_AUTHOR_EMAIL="$(git show -s --format=%ae "${UPSTREAM_COMMIT}")" \
       GIT_AUTHOR_DATE="$(git show -s --format=%aI "${UPSTREAM_COMMIT}")" \
       GIT_COMMITTER_NAME="$(git show -s --format=%cn "${UPSTREAM_COMMIT}")" \
       GIT_COMMITTER_EMAIL="$(git show -s --format=%ce "${UPSTREAM_COMMIT}")" \
       GIT_COMMITTER_DATE="$(git show -s --format=%cI "${UPSTREAM_COMMIT}")" \
       git commit-tree "${UPSTREAM_COMMIT}^{tree}" -F "${MSG_TMP}"
     )"
     rm -f "${MSG_TMP}"
     git checkout -B "upgrade/<new-ver>" "${ROOT_COMMIT}"
     git tag "base-<new-tag>" "${ROOT_COMMIT}"
     ```
3. **Diff Old vs New Base**
   - Compare `<old-base>` against `base-<new-tag>` across the paths touched by our patch series and any upstream changes that overlap our adaptation (already-merged patches, changed APIs/bindings, module pin updates).
4. **Migrate Commits & Resolve Conflicts**
   - Apply patches sequentially with `git am "${PATCH_TMP}"/*.patch`.
   - For **verbatim upstream/PR backports** (e.g., third-party patches awaiting merge in `zephyr-*` such as the `WX Chen` T153 E907/Luckfox/OpenAMP commits), do **not** add our `Signed-off-by` or rewrite their commit message/author — apply them unchanged so they can be dropped cleanly with `git am --skip` once merged upstream.
   - Drop commits already merged upstream (`git am --skip`), adapt conflicting commits to the new upstream base without reverting unrelated upstream changes, and keep every commit atomic (one logical change per commit) and bisect-safe so future `fixup!` commits map cleanly.
   - Remove `${PATCH_TMP}` when finished.
5. **Sync Downstream & Metadata**
   - For `u-boot`, keep `dts/upstream/` aligned with upgraded `linux`.
   - For `zephyr`, align pinned module revisions (`open-amp`, `libmetal`) with upstream `west.yml`.
   - If versions or directory names changed, update `default.xml`, `dev.xml`, `manifest/scripts/*.sh`, `br2`, `armbian-sun8i-t153`, and docs (`t153-review-fix` discovers `base-*` tags dynamically).
   - Run `./build.sh repo export` and update the single rolling patch-series commit in `ext/armbian` and `ext/buildroot` via `git commit --fixup=<anchor>` + `autosquash` (keep anchor subject version-agnostic; never create a second `sync` commit). See `t153-review-fix` **Commit & Approval Matrix**.
6. **Verify & Finalize**
   - Hand off to **`t153-review-fix`** for review, build/schema checks, RAM-only board verification, and [verify-parity.sh](../t153-review-fix/scripts/verify-parity.sh).
   - After verification passes, update/create the target `sun8i-t153/*` branch and report old tag → new tag, dropped/adapted commits, test results, and manual push commands (`--force-with-lease` for any rewritten branch, including integration branches whose rolling patch-series commit was autosquashed).
