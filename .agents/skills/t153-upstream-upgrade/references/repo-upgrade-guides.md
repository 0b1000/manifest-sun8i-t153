# Upstream Remotes

Current repo directories, versions, branches, and `base-*` tags are tracked in `manifest/default.xml`, `manifest/dev.xml`, and each repo's git tags (`git tag --merged HEAD --sort=-version:refname -l 'base-*' | head -n 1`).

| Component | Private Remote (`github`) | Upstream GitHub URL |
| :--- | :--- | :--- |
| `src/linux` | `git@github.com:0b1000/linux-sun8i-t153.git` | `https://github.com/gregkh/linux.git` (stable) / `https://github.com/torvalds/linux.git` (mainline) |
| `src/u-boot` | `git@github.com:0b1000/u-boot-sun8i-t153.git` | `https://github.com/u-boot/u-boot.git` |
| `src/zephyr` | `git@github.com:0b1000/zephyr-sun8i-t153.git` | `https://github.com/zephyrproject-rtos/zephyr.git` |
| `upstream/armbian-build` | *(unmodified upstream)* | `https://github.com/armbian/build.git` |
| `ext/armbian` | `git@github.com:0b1000/armbian-sun8i-t153.git` | *(external `USERPATCHES_PATH` repo)* |
| `upstream/buildroot` | *(unmodified upstream)* | `https://github.com/buildroot/buildroot.git` |
