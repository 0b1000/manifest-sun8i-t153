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

Follow these principles and phases to bring any repo in `/home/citrus/t153/t153-mainline` to **upstream mainline submission standards**. Current repo directories, versions, and branches live in `manifest/default.xml` and `manifest/dev.xml`; discover each repo's base ref dynamically (`git tag --merged HEAD --sort=-version:refname -l 'base-*' | head -n 1`, or `origin/main` when no `base-*` tag exists).

## Core Principles (Priority Order)

1. **Zero Regression** — Changes to shared code, headers, build rules, DT bindings, common configs, or sibling boards must preserve identical behavior for all other devices.
2. **Maximum Reuse** — Reuse existing upstream frameworks, abstractions, match data, callbacks, helpers, DT fallbacks, and build hooks instead of duplicating code or adding redundant paths.
3. **Minimal Diff** — Scope every change strictly to what is required; eliminate dead code, redundant configs, and unrelated edits.
4. **Atomic Commits** — Keep every commit focused on **one single logical change** so future `fixup!` commits map cleanly 1:1 and stay easy to review, revert, or squash.

## Safety Rules

- Treat the vendor SDK only as a read-only hardware fact reference; never copy vendor frameworks or private naming into mainline code.
- Never read or echo local secrets (e.g., `manifest/.env.local`).
- Never guess unverified hardware semantics, timing parameters, maintainer identities, or copyright ownership — stop and confirm with the user.
- Prefer RAM-only verification before modifying persistent flash/storage (except when the task itself verifies persistent flash/env/cold-boot behavior).

## Commit & Approval Matrix

| Change Type | Commit Style | `autosquash` Approval | Notes |
| --- | --- | --- | --- |
| Core repos (`linux-*`, `u-boot-*`, `zephyr-*`): fix/amend existing commit | `git commit --fixup=<orig-hash>` | **Ask user** | Record `ORIG_HEAD` first; save `backup/pre-autosquash-<YYYYMMDD>[-<HHMM>]` before rebasing |
| Core repos: new feature / standalone change | Regular atomic commit | N/A | One logical change per commit |
| Integration repos (`manifest`, `br2-*`, `armbian-build-*`): normal changes | Regular atomic commit | N/A | Scripts, configs, `kernel.its`, docs |
| Integration repos: exported patch series (`br2-*/board/.../patches/`, `armbian-build-*/patch/`) & rolling snapshot (`manifest/MAINLINE_UPSTREAM_PROGRESS.md`) | `git commit --fixup=<single-anchor-commit>` | **No confirmation needed** | **One rolling commit only**; count-free subject (never `(N patches)`). Create the anchor only if none exists; if multiple exist, flag/collapse them; on upstream version bump, `reword` the anchor. Always save a backup branch and verify empty diff vs backup before/after `autosquash` |
| `git push` / `--force-with-lease` (any repo) | N/A | **Ask user** | Required for any rewritten branch, including integration branches whose rolling commit was autosquashed |

Backup branches are kept until the user removes them (do not delete automatically).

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
2. **Minimal Fixes & Commits**
   - Verify each proposed refactor against actual code before applying it (do not apply suggestions blindly).
   - Follow the **Commit & Approval Matrix** above.
   - Mirror any shared DT/binding ABI change across consuming repos immediately.
3. **Holistic Whole-PR Second-Pass Review**
   - Run a **fresh read-only** review over the entire net diff `<base>..HEAD` treated as a single brand-new upstream PR (evaluate code net diff; commit granularity is finalized in Phase 6).
4. **Static, Schema & Build Checks**
   - Run `git diff --check <base>..HEAD` and available linters (`checkpatch.pl`, `dt_binding_check`, `dtbs_check`, `bash -n`).
   - Build out-of-tree for the target board; when changes touch shared code, drivers, common headers, or build rules, also build at least one non-T153 / sibling target.
5. **Runtime Verification**
   - Verify affected paths and core regressions on real hardware (preferring RAM-only per Safety Rules), and honestly report anything untested.
6. **Backup, `autosquash` & Sync**
   - **Core repos (after user approval)**: save backup branch, run `git rebase -i --autosquash <base>`, only drop a commit emptied by `fixup!` after proving zero net change (`git diff --quiet && git diff --cached --quiet HEAD^`), and prove `git diff <backup> HEAD` is empty.
   - **Downstream patch sync (no confirmation needed)**: run `./build.sh repo sync-patches`, then follow the rolling patch-series rule in the **Commit & Approval Matrix**.
7. **Pre-Push Parity Audit**
   - Run [scripts/verify-parity.sh](./scripts/verify-parity.sh) and confirm `RESULT: ALL CHECKS PASSED`.
   - Report exact manual push commands (using `--force-with-lease` for any rewritten branch).
