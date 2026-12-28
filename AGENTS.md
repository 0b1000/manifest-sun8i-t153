# T153 Mainline Workspace Rules

Always operate on this workspace through `./build.sh` instead of ad-hoc `make`, raw `xfel`, manual `git format-patch`, or one-off `python3` serial scripts.

## Primary CLI (`./build.sh`, run from the workspace root)

- **Build / Check**: `./build.sh {kernel,uboot,buildroot,armbian,zephyr} ...` (`./build.sh help <object>` for options)
- **Repos & Patches**: `./build.sh repo {status,check,export}`
- **FEL & RAM Boot**: `./build.sh xfel enter [--baud R]` | `./build.sh xfel ram [--baud R]` | `./build.sh xfel flash [-y] [--baud R] [part]`
- **Serial (CI / AI)**: `./build.sh serial wait <uart0|uart2> <pat>` | `./build.sh serial exec <uart0|uart2> <cmd>` | `./build.sh serial send|recv <uart0|uart2> <src> [dst]`
- **Serial (Human)**: `./build.sh serial uart0 [--baud R]` | `./build.sh serial uart2 [--baud R]`
- **PXE Boot**: `./build.sh pxe {deploy,boot}`
- **Environment Check**: `./build.sh doctor` (read-only environment readiness check)

Parameter precedence: `CLI flag` > `env var` > `manifest/.env.local` > built-in default (`--kebab-case` maps to `UPPER_SNAKE_CASE`). `./build.sh` loads `manifest/.env.local` automatically.
For on-board verification via `xfel ram` / `xfel flash`, always rebuild kernel/U-Boot edits through `./build.sh buildroot` (`build`, `make linux-rebuild`, `make uboot-reconfigure`), since `xfel` only reads `${BR2_OUT}/images/` (not standalone `kernel build` / `uboot build` outputs). Use `xfel ram` for safe RAM-only verification before touching SPI-NAND.

## Safety & Git Rules

- Treat the vendor SDK (`ATK-DLT153S-SDK`) as a read-only hardware reference.
- Never read or echo secrets in `manifest/.env.local` (e.g., `SERIAL_LOGIN_PASS`). If `./build.sh doctor` reports a missing but reliably verifiable setting (e.g., `UART0_DEV`/`UART2_DEV` via `/dev/serial/by-id/`), update `manifest/.env.local` in place (e.g., `sed`) only after user confirmation.
- Never run `git push`, `--force-with-lease`, or core-repo `git rebase --autosquash` without explicit user approval.
- Downstream patch export (`./build.sh repo export`) must maintain **one single rolling commit** per integration repo (`ext/buildroot`, `ext/armbian`) via `git commit --fixup=<anchor>` + `autosquash`.
- **Commit messages**: subject `<= 72` chars (`<scope>: <summary>`); for multi-change commits, use concise 1-line `- ` bullets (no awkward hard wraps; omit filler summaries). Hard-wrap at 75 chars only in `src/linux`/`src/u-boot` for `checkpatch.pl`.

## Workflows (Load On Demand)

- Review, fix, verify, sync patches, or prepare to push: read `.agents/skills/t153-review-fix/SKILL.md`.
- Upgrade an upstream component version: read `.agents/skills/t153-upstream-upgrade/SKILL.md`.
