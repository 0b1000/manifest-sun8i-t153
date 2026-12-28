# Allwinner T153 (`sun8i-t153`) / ATK-DLT153S 主线移植状态

> 仅记录**当前状态、硬件避坑与待办事项**。仓库布局与命令见 [`README.md`](README.md) 及 [`docs/`](docs/)。
>
> **维护原则**：一条信息只写一处；只写无法自动查出的事实（不记 commit 哈希、历史对比或临时产物状态）；原地替换；独立单提交（后续用 `git commit --fixup=` + `autosquash`）。

---

## 1. 目标与工程红线

- **目标**：以 100% 纯开源主线栈（SPL + ARMv7 PSCI + U-Boot Proper + Linux + Buildroot + Zephyr E907）替代原厂闭源方案，达到上游社区提交标准。
- **命名**：统一使用 `sun8i-t153` / `SUN8I_T153` / `sun8i_t153_*`，**严禁**在主线代码与绑定中出现 `sun8iw22` / `sun8iw22p1`。
- **框架复用**：统一走 `spi-sun6i` + `spi-nand` + UBI、`sun4i-drm`、`m_can`、`dwmac-sun55i`、`sun6i-msgbox` + `remoteproc`、`onboard_usb_dev`、`nvmem-reboot-mode`、`sun8i-ce`。
- **门禁**：Commit 独立可编译（Bisect-safe）、Binding 与驱动拆分、附 `Signed-off-by`、`W=1` 与 `checkpatch.pl` 0 errors；仓库目录按 `<项目名>-<x.y>` 命名；无宿主机绝对路径；`README.md` 与 `docs/` 统一英文。

---

## 2. 关键硬件、布局与避坑清单

### 配置边界与操作约束
- **内核配置三层边界**：`linux-7.3/arch/arm/configs/sunxi_defconfig` 保持零改动；Buildroot `linux.fragment` 维护精简 rootfs 内建（`=y`）策略；Armbian `sun8i-t153.conf` 维护内建/模块边界（`PHY_SUN4I_USB`/`USB_MUSB_SUNXI=y`，`RPMSG_*`/`SUN8I_T153_RPROC=m`，`CONFIG_NFS_FS=m`）。
- **操作约束**：改 U-Boot `defconfig`/`.env` 后先跑 `uboot-reconfigure`；改 `linux-7.3`/`u-boot-2026.10` 后跑 `./build.sh repo export`；**未经用户确认，切勿覆盖既有 TF 卡数据分区**。

### 关键地址与硬件限制
- **SRAM `0x40000..0x47fff`**：冷启动 BROM 将 SPL 加载至此（含纯 C DDR4-2133 初始化、`RTC[2]` 进 FEL、失败回退 FEL）；**FEL 下该区间为 BROM USB/堆栈区**，切勿 `xfel write` 写入 SRAM `0x40000`。
- **SRAM_C `0x44000..0x47fff`**：主线 U-Boot ARMv7 PSCI v1.0（`CONFIG_ARMV7_SECURE_BASE`）。
- **DDR4 `0x42100000..0x42400000`**：E907 `no-map` 保留区（1 MiB 对齐避免 ARMv7 `map_lowmem()` `pmd_bad`）；`kernel_addr_r` 须保持 `0x46000000`。
- **SPI-NAND `GD5F4GM8UEYIG`**：烧录统一走 `./build.sh xfel flash`（原因见 [`docs/buildroot.md`](docs/buildroot.md#5-flash-spi-nand-via-buildsh-xfel-flash)）。

### E907 Zephyr (`zephyr-4.5`) 避坑
- **工具链**：Zephyr SDK `1.0.1` GCC `14.3.0` 不接受旧式 `-march=rv32imafcxthead` 打包写法。
- **关键寄存器**：`uart2`（`PB0`/`PB1` func `2`，`PB_CFG0=0x100`，`PB_PULL0=0x130` 上拉 `1`，CCU `0xE08`，CLIC IRQ `20`）；`msgbox_rv`（收 `0x01a06000` ch0，发 `0x03003000` ch2，CCU `0x76C`，CLIC IRQ `182`，硬件强制仅 owner 读写）。
- **CLIC / FPU / Cache**：`CONFIG_CLIC_PARAMETER_MNLBITS=2`；板级默认 `CONFIG_FPU=n`（`rv32imac`），应用可开双精度 FPU（`rv32imafdc`/`ilp32d`）；共享区与 `.resource_table` 须 32 B 对齐并使用 `th.dcache.cpa`/`ipa`。
- **排针共享约束**：`gpioa/b/d/e/j/k` 初始化**不得**清零 bank `IRQ_CTL`/`IRQ_STA`（Linux 用 `PJ0` `hp-det`）；严禁操作 `PK10`（Linux `pwm0_ch6_pk_pins`）；`spi2`/`uart7`/`i2c1`/`i2c4`/`can1` 默认 `disabled`（避免覆写 Linux `spi2` 等外设）。

---

## 3. 当前已验证状态

### 核心链路
- **架构**：4 分区全 UBI（`spl` / `uboot` / `env` / `ubi: boot+fm_seed+rootfs[zstd]+data[autoresize]`）+ TF 卡双纯 `ext4`（`boot.ext4` `extlinux.conf` + `rootfs.ext4`，`PARTUUID=54313533-02`）；U-Boot `fit_conf` 原生多 FDT、`LZ4` `zImage`、`quiet`、保留 `extlinux`/`pxe`/`bootz` 调试能力。
- **RAM / PXE 实测**：`xfel ram` Linux → `login:` **`~2.65s`**（异步 `S40network` + 硬件 TRNG `crng` `0.268s`，`S50e907` `2.47s`，`rpmsg-echo` `2.52s`）；`pxe get`/`pxe boot` 挂载 NFSv3 启动通过。
- **平台状态**：4 核 Cortex-A7（HYP，`PSCIv1.0`），可用内存 **489 MiB**（含 64 MiB CMA）；`reboot efex` 直入 FEL；零核心驱动告警（启用 `esp-hosted-spi` 时 `tainted` 仅源于树外 `esp32_spi`）。

### 已实机验证外设

| 外设 / 子系统 | 驱动 / 配置 | 当前状态 |
| :--- | :--- | :--- |
| **SPI-NAND (`spi0`)** | `spi-sun6i`（`128 B FIFO`/`NEW_SAMPLE_MODE`/`0x6B` 100 MHz）+ U-Boot `spi-sunxi` + `spi-nand` + UBI Fastmap | 识别 `GD5F4GM8UEYIG`（512 MiB），读写校验一致；新 4 分区镜像待 `xfel flash all` 复测冷启动 |
| **Crypto / TRNG (`crypto@3040000`)** | `sun8i-ce` v5 TRNG（非安全 `0x03040000`、`GIC_SPI 52`、含 `"mbus-en"`、`.quality=512`） | `CryptoEngine version 230200`，`crng init done` `0.268s`，`/dev/hwrng` 随机数据与 IRQ 正常、零超时 |
| **以太网 (`gmac0`/`gmac1`)** | `dwmac-sun55i` + `YT8531` | Linux `eth0`/`eth1` 千兆/DHCP/SSH 正常；U-Boot `eth0` DHCP/TFTP/NFSv3/PXE 正常（`BOOTDEV_ETH` 关闭防冷启动等待） |
| **CAN (`can0`/`can1`)** | `m_can_platform`（共享 `"can"`/`"sys"` 复位） | 双路注册正常；`can0` `500 kbps` 环回通过 |
| **SD 卡 (`mmc0`)** | `sunxi-mmc`（`PF6` CD, 50 MHz, 4-bit） | SDHC 热插拔与 SDXC 读写校验一致 |
| **USB Host (`ehci1`)** | `phy-sun4i-usb` + `onboard_usb_dev`（CH334） | 4 口 Hub 枚举与 U 盘读写（`30.19 MiB/s`）校验正常 |
| **基础外设** | `8250_dw`、`i2c-mv64xxx`、`rtc-sun6i`、`sun20i-gpadc`、`pwm-sun4i`、`sun8i_thermal` | `ttyS0/5/7`、`i2c-0..3`、`at24`/`pcf8563`/`rtc0`、`sunxi-sid0`、`iio:device0`、`pwmchip0`、`gpiochip0/1`、`thermal_zone0/1` 就绪 |
| **Audio / Remoteproc** | `sun4i-i2s` + `es8389`、`sun6i-msgbox` + `sun8i_t153_rproc` | 声卡注册就绪（放音/录音待测）；`remoteproc0` 自动加载 `amp_rv0.bin` 并上线 `rpmsg-echo` |
| **G2D (`g2d@5440000`)** | `sun8i-g2d`（V4L2 M2M + RCQ、`64 MiB` CMA） | 识别 `G2D200`（`/dev/video0`，空闲关钟），旋转/缩放/YUV420/CSC 像素级验收通过 |
| **Display 底座** | `sun8i_tcon_top` + `dsi-combophy` + `sun4i_tcon` + `sun6i_mipi_dsi` | 无屏态 `RST_BUS_VIDEO_OUT0` 共存与 64 MiB CMA 通过 |
| **`xfz1986` USB 副屏** | `drm/xfz1986` + `hid-multitouch` + `snd-usb-audio` | `480x480@30 Ergb16` 显示、`/dev/fb0` 与 50 Hz 多点触摸通过；无 VE（JPEG 软编未触发） |
| **SPI2 / ESP-Hosted** | `spi-sun6i`（`esp-hosted-spi` overlay）+ `esp32_spi.ko` | ESP32-C3 Wi-Fi `wlan0` 联网正常（`~1.35 MiB/s`）；仅 BLE 无 A2DP，默认关闭 `radio_service=bt` |
| **E907 (`zephyr-4.5`)** | `atk_dlt153s/t153/e907` | `mtimer`、CLIC IRQ `182`、双精度 FPU、OpenAMP、`gpio`/`spi2` 实机通过；`uart7`/`i2c1`/`i2c4`/`can1` 仅编译验证 |

---

## 4. 待办事项

### A. 实机验收与功能完善
1. **新 4 分区 NAND 与 TF 卡冷启动**：确认后执行 `./build.sh xfel flash all`，复测冷启动总耗时与 `S05data` 自动挂载；烧写 `sdcard.img` 复测 `extlinux.conf` 与 `fdtoverlays`。
2. **未带载外设补测**：`ES8389` 放音/录音及耳机检测；`xfz1986` USB Speaker/Mic；`can0`/`can1` 物理对发；Armbian `v7.3.11` 镜像复测 `run-rpc_pipefs.mount` 与 RPMsg 模块；E907 补齐 1.8 V 扩展 GPIO 引脚映射并在让出 Linux 所有权后实测 `uart7`/`i2c1`/`i2c4`/`can1`。
3. **显示面板实测**：接屏验证 DE v212、`rgb-*`/`lvds` overlay、LVDS/DISPLL 锁频与 `dsi0` 面板驱动（`HX8394`/`ILI9881C`/`HX8399`），补充对应 panel binding YAML。
4. **进阶功能与压测**：`crypto@3040000` cipher/hash v5 ABI（按需）；`cpupll_ccu`/OPP/DVFS；SD 卡 UHS-I 电源域切换；`vdd_cpu` PWM 调压（`PB13`）；G2D `v4l2-compliance` 与 `dma_heap` 零拷贝压测。

### B. 独立专项
- Hawkview VIN / CSI / ISP / VIPP（`vind0@5800800`，无摄像头输入且 `PK`/`PE` 电平冲突，暂缓）。

### C. 上游主线门禁
- 待补 `sparse`（`make C=1`）静态检查。
