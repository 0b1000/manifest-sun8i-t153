# Upstream Remotes

Current repo directories, versions, branches, and `base-*` tags are tracked in `manifest/default.xml`, `manifest/dev.xml`, and each repo's git tags (`git tag --merged HEAD --sort=-version:refname -l 'base-*' | head -n 1`).

| Component | Private Remote (`github`) | Upstream GitHub URL |
| :--- | :--- | :--- |
| `linux-*` | `git@github.com:0b1000/linux-sun8i-t153.git` | `https://github.com/gregkh/linux.git` (stable) / `https://github.com/torvalds/linux.git` (mainline) |
| `u-boot-*` | `git@github.com:0b1000/u-boot-sun8i-t153.git` | `https://github.com/u-boot/u-boot.git` |
| `zephyr-*` | `git@github.com:0b1000/zephyr-sun8i-t153.git` | `https://github.com/zephyrproject-rtos/zephyr.git` |
| `armbian-build-*` | *(unmodified upstream)* | `https://github.com/armbian/build.git` |
| `armbian-sun8i-t153-*` | `git@github.com:0b1000/armbian-sun8i-t153.git` | *(external `USERPATCHES_PATH` repo)* |
| `buildroot-*` | *(unmodified upstream)* | `https://github.com/buildroot/buildroot.git` |
