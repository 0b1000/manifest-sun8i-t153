# Allwinner T153 (`sun8i-t153`) / ATK-DLT153S-NAND 主线移植状态

> 本文档仅记录**当前状态、硬件避坑与待办事项**。环境搭建、仓库布局与构建/检查/刷写命令见 [`README.md`](README.md) 及 [`docs/`](docs/)。
>
> **维护原则**：
> 1. **一条信息只写一处**：不重复 `README.md` 与 `docs/` 中的仓库表、分区表和构建命令。
> 2. **只写无法自动查出的事实**：不记录 commit 哈希、会话内部阶段代号、本机临时产物状态、本机 USB 串口序列号或推送流水账。
> 3. **原地替换，不追加流水账**：状态变化直接覆盖旧描述。
> 4. **独立提交**：本文档始终保持为单个提交，后续更新使用 `git commit --fixup=` 并在获批后 `autosquash` 合入，避免占用 git log。

---

## 1. 目标与工程红线

- **目标**：以 **100% 纯开源主线栈**（开源 U-Boot SPL + ARMv7 PSCI + U-Boot Proper + 主线 Linux + 上游 Buildroot + Zephyr E907）完整替代原厂闭源驱动与私有框架，所有代码、绑定与补丁序列均需达到上游社区（`linux-sunxi` / `u-boot` / Buildroot / Zephyr）主线提交标准。
- **工程红线**：
  1. **主线标准命名 `sun8i-t153`**：文件名、DT `compatible`、节点名使用 `sun8i-t153`；Kconfig、宏、C 符号使用 `SUN8I_T153` / `sun8i_t153_*`；**严禁**在主线代码与绑定中出现 `sun8iw22` / `sun8iw22p1`（BSP 内部代号仅作核对参考）。
  2. **复用主线框架**：禁止引入 `awnand`/NFTL、`Disp2`、`sunxi_can`、`sunxi-gmac`、`rpbuf` 等私有实现，统一走 `spi-sun6i` + `spi-nand` + UBI、`sun4i-drm`、`m_can`、`dwmac-sun55i`、`sun6i-msgbox` + `remoteproc`、`onboard_usb_dev`、`nvmem-reboot-mode`。
  3. **提交与静态门禁**：所有 Commit 必须独立可编译（Bisect-safe）、Binding 与驱动拆分、附带 `Signed-off-by` 与正文；源码树保持干净，交叉编译 `W=1` 与 `checkpatch.pl` 均须 0 errors。
  4. **目录与文档规范**：仓库目录按 `<项目名>-<x.y>`（`major.minor`）命名；文档与配置中不得出现宿主机绝对路径；`README.md` 与 `docs/` 统一使用英文。

---

## 2. 关键硬件、布局与适配备忘

### 配置边界与仓库备忘（补充 `docs/`）
- **内核配置三层边界**：`linux-7.3/arch/arm/configs/sunxi_defconfig` 保持零改动（核心 `SUN8I_T153_CCU*` / `PINCTRL_SUN8I_T153*` 等已在 Kconfig 中默认开启）；Buildroot `linux.fragment` 维护精简 rootfs 所需的 built-in（`=y`）策略；Armbian `config/sources/families/sun8i-t153.conf`（`custom_kernel_config__sun8i_t153()`）维护内建/模块化边界——其中 `PHY_SUN4I_USB`、`USB_MUSB_SUNXI` 为 `=y` 内建，`RPMSG_VIRTIO/CHAR/CTRL` 与 `SUN8I_T153_RPROC` 为 `=m` 模块，`linux-sun8i-t153-current.config` 保留 `CONFIG_NFS_FS=m`。
- **历史归档**：`linux-sun8i-t153` 仓保留 `sun8i-t153/6.18` 归档分支（不入 manifest）。
- **私有仓基线**：`linux-sun8i-t153`、`u-boot-sun8i-t153`、`armbian-build-sun8i-t153` 的基线已重铸为独立根提交（`base-v*`）。
- **SPL 特性**：`sunxi-spl.bin`（`0x40000` BROM 入口）含纯 C DDR4-2133 初始化、`RTC[2]` 软件标记自动进 FEL、启动失败回退 FEL。

### 硬件关键地址与避坑清单
- **SRAM `0x40000..0x47fff`**：SPI-NAND 冷启动时 BROM 将 `eGON.BT0` SPL 加载到 SRAM `0x40000`；**FEL 模式下该 SRAM 区间是 BROM 自身 USB/堆栈区**，切勿在 FEL 下用 `xfel write` 向 SRAM `0x40000` 写入（与 SPI-NAND Flash 偏移 `0x40000` / `mtd1` 不同）。
- **SPI-NAND `GD5F4GM8UEYIG` 烧录 / ECC（冷 vs 热 FEL）**：统一使用 `./build.sh xfel flash`（RAM U-Boot `mtd`），原因见 [`docs/buildroot.md`](docs/buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash)。
- `0x44000..0x47fff`：SRAM_C 驻留主线 U-Boot ARMv7 PSCI v1.0 安全监控代码（`CONFIG_ARMV7_SECURE_BASE`）。
- `0x42100000..0x42400000`：E907 `no-map` 保留区（1 MiB 对齐避免 ARMv7 `map_lowmem()` `pmd_bad`）；U-Boot `kernel_addr_r` 必须保持 `0x46000000`。
- **操作约束**：改动 U-Boot `defconfig` 或 `.env` 后先跑 `uboot-reconfigure`；改动 `linux-7.3` 或 `u-boot-2026.10` 后运行 `./build.sh repo export`；**未经用户明确确认，切勿覆盖既有 TF 卡数据分区**。

### E907 Zephyr (`zephyr-4.5`) 硬件与工具链避坑
- **上游基线**：基于 Zephyr `v4.5.1`（`base-v4.5.1`），含 T153 E907 支持与 `.resource_table` `__used` 修复。
- **工具链限制**：Zephyr SDK `1.0.1` 的 GCC `14.3.0` 不接受旧式 `-march=rv32imafcxthead` 打包写法。
- **关键寄存器与并发约束**：
  - `uart2`（`PB0`/`PB1`，func `2`，`PB_CFG0=0x100`，`PB_PULL0=0x130` 上拉 `1`），CCU `0xE08`，CLIC IRQ `20`。
  - `msgbox_rv`：E907 收 `0x01a06000` ch0，发 `0x03003000` ch2，CCU `0x76C`，CLIC IRQ `182`（硬件强制仅 owner 可写 `RD_IRQ_EN` 与读 RX `MSG_DATA`）。
  - CLIC：`CONFIG_CLIC_PARAMETER_MNLBITS=2`（`CLICINFO=0x00a00100`, `num=256`, `intctlbits=5`）。
  - FPU：板级默认 `CONFIG_FPU=n`（`rv32imac`/`ilp32`/`medlow`）；应用层可按需开启 `CONFIG_FPU=y` + `CONFIG_FPU_SHARING=y`（`rv32imafdc`/`ilp32d`）。
  - Cache：`libmetal` 同步复用 `th.dcache.cpa` / `th.dcache.ipa`；共享区与 `.resource_table` 须 32 字节对齐 flush/invd。
  - 扩展排针共享 GPIO/外设约束：`gpioa/b/d/e/j/k` 初始化**不得**清零 bank 级 `IRQ_CTL`/`IRQ_STA`（实测 `PJ_IRQ_CTL=0x1`，Linux 已使用 `PJ0` `hp-det`）；严禁操作 `PK10`（Linux `pwm0_ch6_pk_pins`）；`spi2`/`uart7`/`i2c1`/`i2c4`/`can1` 默认 `disabled`（`spi2` 归属 Linux ESP-Hosted overlay，避免 E907 启动时覆写 `SPI2_CLK_REG` `0x02002F10`；需通过 overlay 启用并先让出 Linux 所有权）。

---

## 3. 当前已验证状态（Linux `uart0` 无卡冷启动通过）

### 核心链路与实测指标
- **冷启动链路**：`T153 BROM → 开源 SPL → 主线 U-Boot 2026.10 (ARMv7 PSCI v1.0, Core: 66 devices) → kernel.itb (SHA256 OK) → ubi0:rootfs (Fastmap) → 主线 Linux v7.3.10 → E907 (amp_rv0.bin / remoteproc0 自启) → Buildroot login: root`
- **冷启动耗时**（`xfel reset`）：总墙钟约 `41.1s` 到达 `login:`（`ubi0: attached by fastmap`，内核 `10.59s` 完成 UBI 挂载、`30.66s` 拉起 `remoteproc0` 与 `rpmsg-echo`）。
- **内核状态**：`Linux atk-dlt153s-nand 7.3.10 SMP`，`TAINTED=0`（`Not tainted`），零 `ubi_update_fastmap`、`es8389`、`DAPM`、`m_can`、`clk` 或 `reset` 告警。
- **内核启动参数**：`console=ttyS0,115200 root=ubi0:rootfs rootfstype=ubifs ubi.mtd=ubi,0,0,0,1 ubi.fm_autoconvert=1 rw`（关键时钟已在 `ccu-sun8i-t153{,-r}.c` 标记为 `CLK_IS_CRITICAL`，无需 `clk_ignore_unused` / `earlycon`）。
- **CPU / 内存 / FEL**：4 核 Cortex-A7（HYP 模式，`PSCIv1.0`）上线，可用内存 **489 MiB**（含 16 MiB CMA）；`reboot efex` 实测免按键直接进入 `AWUSBFEX ID=0x00192200(T153)`。
- **构建与静态门禁**：`Arm 14.2.rel1`（`BR2_TOOLCHAIN_EXTERNAL_ARM_ARM=y`）全新全量构建 `v7.3.10` + `u-boot-2026.10` 通过；`linux-7.3`（`checkpatch.pl --strict` 0 errors，修改文件及 `es8389.c` 树外 `W=1` 0 warnings）与 `u-boot-2026.10`（`checkpatch.pl` 0 errors、`dts/upstream/` 与 `linux-7.3` 同步）均已通过。

### 已实机验证外设矩阵

| 外设 / 子系统 | 驱动 / 配置方案 | 实机验收结果 |
| :--- | :--- | :--- |
| **SPI-NAND (`spi0`)** | `spi-sun6i`（Linux 4-bit @ 100 MHz，U-Boot 1-bit @ 50 MHz）+ `spi-nand` + UBI Fastmap | 识别 `GD5F4GM8UEYIG`（512 MiB），零 ECC 错误挂载 UBIFS；`mtd3` 回读 SHA256 一致 |
| **以太网 (`gmac0`/`gmac1`)** | `dwmac-sun55i`（`SYSCON_ETCS_INT_GMII`）+ `YT8531`（`motorcomm,keep-pll-enabled`/`auto-sleep-disabled`） | Linux：`eth0`/`eth1` 千兆全双工正常，`eth1` DHCP、`ping` 0% 丢包（`0.53 ms` RTT）及 Dropbear SSH 正常；U-Boot 2026.10：`eth0`（`EQOS_AXI_WIDTH_64`）实测 DHCP（冷启动 `257 ms` / 热启动 `5 ms`）、`ping`、TFTP（`zImage` `987.3 KiB/s`、DTB `818.4 KiB/s`）及 NFSv3/TCP root 启动通过；关闭 `CONFIG_BOOTDEV_ETH` 后 `bootflow scan -b` 直接跳过 PXE/DHCP 重试（手动 `dhcp`/`tftp`/`pxe`/`nfs` 命令保留） |
| **CAN (`can0`/`can1`)** | `m_can_platform`（共享 `"can"`/`"sys"` 复位） | `can0`/`can1`（`version=33`）注册正常；`can0` `500 kbps` 环回收发 `1/1` 包、0 错误（`ERROR-ACTIVE`） |
| **SD 卡 (`mmc0`)** | `sunxi-mmc`（`PF6` CD, 50 MHz, 4-bit） | 识别 `SC32G` 29.7 GiB SDHC（`mmcblk0p1`）并支持热拔插；58.2 GiB SDXC 读写 SHA256 一致 |
| **USB Host (`ehci1`)** | `phy-sun4i-usb`（`AWPHY v101` + `top_lock`）+ `onboard_usb_dev`（`wch_ch334_data` + `VENDOR_ID_WCH`） | 自动枚举 `1a86:8091` CH334 4 口 Hub；U 盘读取 `30.19 MiB/s` 且 SHA256 一致 |
| **UART / I2C / RTC / ADC / PWM / NVMEM** | `8250_dw`、`i2c-mv64xxx`、`rtc-sun6i`、`sun20i-gpadc`、`pwm-sun4i` | `ttyS0/5/7`、`i2c-0..3`、`at24`（`0x54`）、`pcf8563`（`rtc1`）、`rtc0`、`sunxi-sid0`、`iio:device0`、`pwmchip0`、`gpiochip0/1` 就绪 |
| **Audio / Remoteproc** | `sun4i-i2s` + `es8389`、`sun6i-msgbox` + `sun8i_t153_rproc`（`kfifo`） | `card 0: ATK-DLT153S ES8389` + `Headphones` 注册就绪（零 WARN，播音录音待带载实测）；`remoteproc0` 开机自动加载 `/lib/firmware/amp_rv0.bin`（`29828` B），`state=running`，创建 `/dev/rpmsg_ctrl0` 与 `rpmsg-echo`（addr `0x400`） |
| **SPI2 / ESP-Hosted** | `spi-sun6i`（`spi2@4027000`, overlay `esp-hosted-spi`）+ `esp-hosted-linux`（`esp32_spi.ko`, `NG-1.0.6.0.43`） | **实机通过**（ESP32-C3, Mode 2, `24 MHz`）：`PE_CFG0=0x13366661`、`PE_PULL0=0x00000104`（`PE1`/`PE4` 上拉）；`PK_EINT_DEB=0x51`（`input-debounce` 1.33 µs）；`wireless-regdb` / `wpa_supplicant`（`ctrl_iface`/`cli`/`passphrase`）已内置；Wi-Fi `wlan0`（`ec:da:3b:d1:2b:48`）扫描、连网、DHCP、ping 与下载 `1.35 MiB/s`（`11.34 Mbps`）`0` 错 `0` 超时；BLE 5.0 `hci0` 曾实测通过（`ec:da:3b:d1:2b:4a`、抓到 3 条广播且与 `wlan0` 共存正常），因 ESP32-C3 仅 BLE 不支持 A2DP 蓝牙耳机，已默认关闭 `radio_service=bt` 自启并移除 `bluez5_utils`（保留内核 `CONFIG_BT=y` 满足驱动编译依赖） |
| **E907 协处理器 (`zephyr-4.5`)** | `atk_dlt153s_nand/t153/e907`（`uart2`、`msgbox_rv`、OpenAMP、`gpio`/`spi`/`i2c`/`can` 驱动） | **实机通过**：`mtimer` `k_msleep(200)` × 4 实测 `200..201 ms`、CLIC IRQ `182` 触发/排空/W1C、双精度 FPU 双线程校验、OpenAMP `/dev/rpmsg0` **5/5** 双向 Echo 与复启；`gpioa/b/d/e/j/k` 就绪，`PK7/8/9/11`/`PE8`/`PA23`/`PJ1` 读写与上下拉 `PASS`（`PK10` 与 Linux `PJ0` 未受影响）；`spi2`（`0x02002F10=0x80000000`, `0x02002F14=0x00010001`, `PE_CFG0=0x13366661`）4B/80B 跨 FIFO 传输 `PASS`；`uart7`/`i2c1`/`i2c4`/`can1` 已通过 overlay 编译验证（因主线 Linux 已占用，未在实机开启） |

---

## 4. 待办事项

### A. 外设深测与体验完善
1. **未带载实测项补测**：
   - `ES8389` 播音/录音（`amixer` / `aplay` / `speaker-test` / `arecord`）及耳机插拔检测；
   - `can0` / `can1` 双路物理对发收发验证；
   - E907 Zephyr：补充扩展排针 1.8 V `GPIO0/1/2/4`（`IRQ-IO0/1/2/4`）原理图引脚映射；在让出 Linux 所有权后通过 overlay 实测 `uart7`/`i2c1`/`i2c4`/`can1`；按需扩展 PWM 与业务服务；
   - Armbian `v7.3.10` 新镜像（经确认后刷写 TF 卡）上板复测 `run-rpc_pipefs.mount`、RPMsg 模块（`RPMSG_VIRTIO/CHAR/CTRL=m`）与零 WARN。
2. **显示与屏幕实测**：`sun8i-t153-atk-dlt153s-nand-rgb-7-600p` 为 SDK 占位 overlay 复合目标（实际板卡未接该屏）；待具备对应屏幕后实机加载 `.dtbo`，验证 DE v212 在 `sun8i_mixer.c` 下的显示输出及 `dsi0combophy` 时钟依赖。
3. **性能优化与传感器**：
   - 当前实机 Fastmap 稳定启动无告警（`available PEBs: 197`）；如全新烧录 `rootfs.ubi` 首启复现 `err=-28`，再调小 `BR2_TARGET_ROOTFS_UBIFS_MAXLEBCNT`（当前 `3716`）；
   - 排查 `spi-sun6i.c` 在 4-bit @ 100 MHz 下性能低于 1-bit @ 50 MHz 的原因；
   - 在 `sun8i-t153.dtsi` 补充 `thermal-zones` 节点导出温度，并推进 `cpupll_ccu` / OPP / DVFS 支持；
   - 若需支持 SD 卡 UHS-I（SDR50/SDR104），在 `pinctrl-sunxi.c` 补充 V3 电源域切换（`0x40`/`0x48`/`0x70`）；若需启用 `vdd_cpu` PWM 调压（PB13），核对 `pwmcs0` 扩展寄存器。

### B. 专项独立驱动（与现有主线架构不兼容，需单独立项）
- Hawkview VIN / CSI / ISP / VIPP（`vind0@5800800`）
- G2D v2/RCQ 2D 加速引擎（`g2d@5440000`）

### C. 主线提交标准门禁
- `make dt_binding_check` 与 `make dtbs_check` 已通过；待补 `sparse`（`make C=1`）静态检查，并确保 `MAINTAINERS`、补丁拆分与提交说明满足上游主线标准。
