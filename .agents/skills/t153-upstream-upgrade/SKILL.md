---
name: t153-upstream-upgrade
description: >-
  Use this skill when upgrading or syncing any upstream component version in
  the Allwinner T153 (sun8i-t153 / ATK-DLT153S-NAND) mainline workspace
  (linux, u-boot, zephyr, armbian-build, buildroot). Covers fetching the new
  upstream tag as a re-rooted base-v* snapshot, diffing old vs new bases,
  migrating existing commits and resolving conflicts, updating downstream
  repos/manifests, and handing off verification to t153-review-fix.
---

# T153 Upstream Version Upgrade Workflow

The four patched private repositories (`linux-*`, `u-boot-*`, `zephyr-*`, `armbian-build-*`) use **re-rooted single-commit upstream base snapshots** (`base-v*` is the sole root commit, `shallow=true`). Do **not** run naive `git rebase <upstream-tag>` across unrelated histories.

See [references/repo-upgrade-guides.md](./references/repo-upgrade-guides.md) for repo remotes and base tags.

## Safety Rules

- Keep the previous branch intact (point upgrade: create `backup/pre-upgrade-<YYYYMMDD>`; major/minor upgrade: keep `sun8i-t153/<old>` archived and create `sun8i-t153/<new>`).
- Never modify `/home/citrus/t153/ATK-DLT153S-SDK`, read `manifest/.env.local`, or push/force-push without explicit user confirmation.
- Upgrade bottom-up: `linux` → `u-boot` → `zephyr` (plus module pins) → `buildroot` / `br2` → `armbian-build` → `manifest`.

## Workflow

1. **Snapshot & Export**
   - Ensure the repo is clean, create `backup/pre-upgrade-<YYYYMMDD>`, and export current commits:
     ```bash
     PATCH_TMP="$(mktemp -d)"
     git format-patch -o "${PATCH_TMP}" "<old-base>..HEAD"
     ```
2. **Fetch New Base**
   - Fetch the target upstream tag at `--depth=1` onto a new orphan commit and tag it:
     ```bash
     git fetch --depth=1 <upstream-remote> "refs/tags/<new-tag>:refs/tags/<new-tag>"
     git checkout --orphan "upgrade/<new-ver>" "<new-tag>"
     git commit -m "base: <component> <new-tag>"
     git tag "base-<new-tag>"
     ```
3. **Diff Old vs New Base**
   - Compare `<old-base>` against `base-<new-tag>` across the paths touched by our patch series and any upstream changes that overlap our adaptation (already-merged patches, changed APIs/bindings, module pin updates).
4. **Migrate Commits & Resolve Conflicts**
   - Apply patches sequentially with `git am "${PATCH_TMP}"/*.patch`.
   - Drop commits already merged upstream (`git am --skip`), adapt conflicting commits to the new upstream base without reverting unrelated upstream changes, and keep every commit atomic (one logical change per commit) and bisect-safe so future `fixup!` commits map cleanly.
   - Remove `${PATCH_TMP}` when finished.
5. **Sync Downstream & Metadata**
   - For `u-boot`, keep `dts/upstream/` aligned with upgraded `linux`.
   - For `zephyr`, align pinned module revisions (`open-amp`, `libmetal`) with upstream `west.yml`.
   - If versions or directory names changed, update `default.xml`, `dev.xml`, `manifest/scripts/*.sh`, `br2`, `armbian-build`, and docs (`t153-review-fix` discovers `base-*` tags dynamically).
   - Run `./build.sh repo sync-patches` and update the single rolling patch-series commit in `armbian-build-*` and `br2-sun8i-t153-*` via `git commit --fixup=<anchor>` + `autosquash` (rewording the version in the anchor subject if changed; never create a second `sync` commit). See `t153-review-fix` **Commit & Approval Matrix**.
6. **Verify & Finalize**
   - Hand off to **`t153-review-fix`** for review, build/schema checks, RAM-only board verification, and [verify-parity.sh](../t153-review-fix/scripts/verify-parity.sh).
   - After verification passes, update/create the target `sun8i-t153/*` branch and report old tag → new tag, dropped/adapted commits, test results, and manual push commands (`--force-with-lease` for any rewritten branch, including integration branches whose rolling patch-series commit was autosquashed).
