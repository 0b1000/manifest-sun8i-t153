# T153 Mainline Workspace Rules

Always operate on this workspace through `./build.sh` instead of ad-hoc `make`, raw `xfel`, manual `git format-patch`, or one-off `python3` serial scripts.

## Primary CLI (`./build.sh`, run from the workspace root)

- **Build / Check**: `./build.sh {kernel,uboot,buildroot,armbian,zephyr} ...` (`./build.sh help <object>` for options)
- **Repos & Patches**: `./build.sh repo {status,check,sync-patches}`
- **FEL & RAM Boot**: `./build.sh xfel enter` | `./build.sh xfel ram [--boot]` | `./build.sh xfel flash [part]`
- **Serial (CI / AI)**: `./build.sh serial wait <uart0|uart2> <pat>` | `./build.sh serial exec <uart0|uart2> <cmd>`
- **Serial (Human)**: `./build.sh serial uart0 [baud]` | `./build.sh serial uart2 [baud]`
- **Network Boot**: `./build.sh net {deploy,boot}`
- **Environment Check**: `./build.sh doctor` (read-only, privacy-safe readiness check)

Use `xfel ram --boot` for safe RAM-only verification before touching SPI-NAND. `./build.sh` loads `manifest/.env.local` automatically.

## Safety & Git Rules

- Treat the vendor SDK (`ATK-DLT153S-SDK`) as a read-only hardware reference.
- Never read or echo `manifest/.env.local`. If `./build.sh doctor` reports a missing but reliably verifiable setting (e.g., `UART0_DEV`/`UART2_DEV` via `/dev/serial/by-id/`), update `manifest/.env.local` in place (e.g., `sed`) only after user confirmation.
- Never run `git push`, `--force-with-lease`, or core-repo `git rebase --autosquash` without explicit user approval.
- Downstream patch sync (`./build.sh repo sync-patches`) must maintain **one single rolling commit** per integration repo (`br2-*`, `armbian-build-*`) via `git commit --fixup=<anchor>` + `autosquash`.

## Workflows (Load On Demand)

- Review, fix, verify, sync patches, or prepare to push: read `.agents/skills/t153-review-fix/SKILL.md`.
- Upgrade an upstream component version: read `.agents/skills/t153-upstream-upgrade/SKILL.md`.
