---
name: t153-review-fix
description: >-
  Use this skill when reviewing, auditing, fixing, verifying, or preparing to
  push any repository in the Allwinner T153 (sun8i-t153 / ATK-DLT153S-NAND)
  mainline workspace (linux-*, u-boot-*, zephyr-*, armbian-build-*,
  br2-sun8i-t153-*, manifest). Enforces zero regression, maximum reuse,
  minimal diff, atomic commits, holistic whole-PR reviews, and parity checks.
---

# T153 Mainline Review & Fix Workflow

Follow these principles and phases to bring any repo in `/home/citrus/t153/t153-mainline` to **upstream mainline submission standards**. Current repo directories, versions, and branches live in `manifest/default.xml` and `manifest/dev.xml`; discover each repo's base ref dynamically (`git tag --merged HEAD --sort=-version:refname -l 'base-*' | head -n 1`, or `origin/main` for integration repos).

## Core Principles (Priority Order)

1. **Zero Regression** — Changes to shared code, headers, build rules, DT bindings, common configs, or sibling boards must preserve identical behavior for all other devices.
2. **Maximum Reuse** — Reuse existing upstream frameworks, abstractions, match data, callbacks, helpers, DT fallbacks, and build hooks instead of duplicating code or adding redundant paths.
3. **Minimal Diff** — Scope every change strictly to what is required; eliminate dead code, redundant configs, and unrelated edits.
4. **Atomic Commits** — Keep every commit focused on **one single logical change** so future `fixup!` commits map cleanly 1:1 and stay easy to review, revert, or squash.

## Safety Rules

- Treat the vendor SDK only as a read-only hardware fact reference; never copy vendor frameworks or private naming into mainline code.
- Never read or echo local secrets (e.g., `manifest/.env.local`).
- Never guess unverified hardware semantics, timing parameters, maintainer identities, or copyright ownership — stop and confirm with the user.
- Prefer RAM-only verification before modifying persistent flash/storage.
- Never run `git push`, `force-push`, or `git rebase --autosquash` without explicit user approval.

## Review Axes (Apply to Every Diff)

- **Shared-path isolation**: Are new fields, callbacks, quirks, and error paths strictly gated, NULL-safe, and equivalent for existing users?
- **Concurrency & lifecycle**: Are locks, barriers, probe/remove symmetry, error unwinds, and async buffer lifetimes sound?
- **Binding & ABI compatibility**: Are existing schemas preserved without tightening legacy constraints, and are new ABIs clean and cross-repo consistent?
- **Reuse & necessity**: Can any added code, driver variant, config option, or script be dropped by reusing existing upstream behavior?
- **Configuration & integration hygiene**: Are Kconfig dependencies tight, configs minimal, and scripts safe/atomic against bad paths or partial failures?
- **Cross-repo parity**: Are shared DTS/bindings/headers and exported patch series identical across consuming repositories?

## 7-Phase Workflow

1. **Per-Repo Read-Only Review**
   - Review each repository independently with strict evidence (`commit`, `file:line`, diff snippet).
   - Separate modified existing files (regression matrix) from newly added files (reuse audit).
   - Rank findings `P0` (regression/correctness) → `P1` (high risk/missing reuse) → `P2` (non-minimal/redundancy) → `P3` (hygiene/docs), and explicitly list **Verified Safe** vs **Not Covered**.
2. **Minimal Fixes (`fixup!` for Core Repos)**
   - Record `ORIG_HEAD` before editing.
   - Verify each proposed refactor against actual code before applying it (do not apply suggestions blindly).
   - For core patched repos (`linux-*`, `u-boot-*`, `zephyr-*`), use `git commit --fixup=<orig-hash>` **only** to fix or amend an existing commit in the series; use **regular atomic commits** for new features or standalone changes.
   - For integration repos (`manifest`, `br2-*`, `armbian-build-*`), use regular atomic commits — **exceptions**: rolling snapshots (`manifest/MAINLINE_UPSTREAM_PROGRESS.md`) and exported patch series (`br2-*/board/.../patches/`, `armbian-build-*/patch/`) stay maintained via `git commit --fixup=` + `autosquash` (after approval) to avoid log spam.
   - Mirror any shared DT/binding ABI change across consuming repos immediately.
3. **Holistic Whole-PR Second-Pass Review**
   - Run a **fresh read-only** review over the entire net diff `<base>..HEAD` treated as a single brand-new upstream PR — do **not** only inspect the `fixup!` commits.
4. **Static, Schema & Multi-Target Build Checks**
   - Run `git diff --check <base>..HEAD` and available linters (`checkpatch.pl`, `dt_binding_check`, `dtbs_check`, `bash -n`).
   - Build out-of-tree covering both the target board and at least one non-T153 / sibling target to catch regressions.
5. **Runtime Verification**
   - Verify affected paths and core regressions on real hardware (RAM-only where applicable), and honestly report anything untested.
6. **Backup, `autosquash` & Sync (After Approval)**
   - Save a `backup/pre-autosquash-<YYYYMMDD>` branch in each core repo before running `git rebase -i --autosquash <base>`.
   - Only drop a commit emptied by `fixup!` after proving zero net change (`git diff --quiet && git diff --cached --quiet HEAD^`).
   - Prove `git diff backup/pre-autosquash-<YYYYMMDD> HEAD` is empty.
   - Run `./build.sh repo sync-patches` and commit synced patches in downstream integration repos via `git commit --fixup=<patch-series-commit>` (autosquashed after approval to avoid repeated `sync`/`refresh` log spam).
7. **Pre-Push Parity Audit**
   - Run [scripts/verify-parity.sh](./scripts/verify-parity.sh) and confirm `RESULT: ALL CHECKS PASSED`.
   - Report exact manual push commands (`--force-with-lease` only for rewritten core branches).
